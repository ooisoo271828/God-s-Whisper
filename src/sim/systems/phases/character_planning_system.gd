class_name CharacterPlanningSystem
extends RefCounted

const STIMULUS_SCRIPT := preload("res://src/sim/planning/character_issue_stimulus.gd")
const FACTORY_SCRIPT := preload("res://src/sim/planning/character_issue_factory.gd")
const PRIORITY_RESOLVER_SCRIPT := preload("res://src/sim/planning/issue_priority_resolver.gd")
const DEPTH_RESOLVER_SCRIPT := preload("res://src/sim/planning/planning_depth_resolver.gd")
const STRATEGY_PLANNER_SCRIPT := preload("res://src/sim/planning/character_strategy_planner.gd")
const ORGANIZATION_TASK_EXECUTION_SCRIPT := preload("res://src/sim/organizations/organization_task_execution_service.gd")

var _calendar_service: CalendarService
var _issue_factory := FACTORY_SCRIPT.new()
var _priority_resolver := PRIORITY_RESOLVER_SCRIPT.new()
var _depth_resolver := DEPTH_RESOLVER_SCRIPT.new()
var _strategy_planner: RefCounted
var _event_specs: Array[Dictionary] = []
var _challenge_by_location_definition_id: Dictionary = {}
var _organization_tasks: RefCounted


func _init(calendar_service: CalendarService, catalog: ConfigCatalog) -> void:
	_calendar_service = calendar_service
	_strategy_planner = STRATEGY_PLANNER_SCRIPT.new(catalog)
	_organization_tasks = ORGANIZATION_TASK_EXECUTION_SCRIPT.new(catalog)
	for row: Dictionary in catalog.get_csv_rows(&"wilderness_challenges"):
		_challenge_by_location_definition_id[StringName(row["location_id"])] = row


func execute(world_state: WorldState) -> Array[String]:
	_event_specs.clear()
	var errors: Array[String] = []
	errors.append_array(_organization_tasks.get_errors())
	var date := _calendar_service.date_from_sim_tick(world_state.absolute_sim_tick)
	if date == null:
		return ["人物规划阶段无法读取当前历法日期。"]
	var actor_ids: Array[int] = []
	var depth_counts: Dictionary = {}
	var selected_issue_type_counts: Dictionary = {}
	for character_runtime_id: int in world_state.characters.get_runtime_ids():
		var character: Variant = world_state.characters.get_character(character_runtime_id)
		actor_ids.append(character.runtime_id)
		var task_result: Dictionary = _organization_tasks.process_character(world_state, character)
		errors.append_array(task_result.get("errors", []))
		for task_event_spec: Dictionary in task_result.get("event_specs", []):
			(task_event_spec["payload"] as Dictionary)["month_index"] = world_state.flow_state.month_index
			_event_specs.append(task_event_spec)
		var created_ids: Array[int] = []
		var updated_ids: Array[int] = []
		var stimuli: Array = _collect_stimuli(world_state, character, date)
		for stimulus: Variant in stimuli:
			var result: Dictionary = _issue_factory.upsert_issue(world_state, character, stimulus)
			errors.append_array(result.get("errors", []))
			var issue: Variant = result.get("issue")
			if issue == null:
				continue
			if bool(result.get("created", false)):
				created_ids.append(issue.runtime_id)
			elif bool(result.get("updated", false)):
				updated_ids.append(issue.runtime_id)
		if not errors.is_empty():
			continue
		var decision: Variant = character.decision_state
		var selected: Variant = _priority_resolver.select_highest(decision.issues)
		var depth_result: Dictionary = _depth_resolver.resolve(decision, selected, world_state.flow_state.month_index)
		var depth: StringName = depth_result["depth"]
		if selected != null and selected.status == &"new":
			selected.status = &"in_progress"
		var strategy_result: Dictionary = _strategy_planner.plan(
			world_state,
			character,
			selected,
			depth,
			world_state.flow_state.month_start_sim_tick,
			world_state.flow_state.next_month_sim_tick
		)
		errors.append_array(strategy_result.get("errors", []))
		if not errors.is_empty():
			continue
		decision.selected_issue_runtime_id = 0 if selected == null else selected.runtime_id
		decision.last_selected_issue_runtime_id = decision.selected_issue_runtime_id
		decision.last_planned_issue_revision = 0 if selected == null else selected.revision
		decision.last_planning_depth = depth
		decision.last_planning_month_index = world_state.flow_state.month_index
		decision.last_decision_explanation = {
			"active_issue_count": _active_issue_count(decision.issues),
			"created_issue_runtime_ids": created_ids,
			"depth_reason_code": String(depth_result["reason_code"]),
			"planning_depth": String(depth),
			"selected_issue_priority": "" if selected == null else String(selected.priority_tier),
			"selected_issue_runtime_id": decision.selected_issue_runtime_id,
			"selected_issue_type_id": "" if selected == null else String(selected.issue_type_id),
			"strategy_planning": strategy_result.duplicate(true),
			"updated_issue_runtime_ids": updated_ids,
		}
		decision.decision_state_version += 1
		_increment_count(depth_counts, String(depth))
		_increment_count(selected_issue_type_counts, String(decision.last_decision_explanation["selected_issue_type_id"]))
	if errors.is_empty() and not actor_ids.is_empty():
		_event_specs.append({
			"actor_ids": actor_ids,
			"event_type": &"character_planning_batch_evaluated",
			"payload": {
				"character_count": actor_ids.size(),
				"planning_depth_counts": depth_counts,
				"month_index": world_state.flow_state.month_index,
				"selected_issue_type_counts": selected_issue_type_counts,
			},
			"priority": 44,
			"result_code": &"character_planning_evaluated",
		})
	return errors


func drain_domain_event_specs() -> Array[Dictionary]:
	var result: Array[Dictionary] = _event_specs.duplicate(true)
	_event_specs.clear()
	return result


func _collect_stimuli(world_state: WorldState, character: Variant, date: LunarDateSnapshot) -> Array:
	var result: Array = []
	var decision: Variant = character.decision_state
	if character.life_state != &"alive":
		return result
	if character.vital_state.injury_severity > 0:
		var injury_priority: StringName = &"emergency" if character.vital_state.injury_severity >= 60 else &"critical_timed"
		result.append(_make_stimulus(
			&"issue_injury_recovery", &"survival_threat", &"self_state", character.runtime_id,
			0, injury_priority, &"local_repair", character.vital_state.injury_severity,
			&"injury_requires_recovery", {"injury_severity": character.vital_state.injury_severity}
		))
	if character.livelihood_state.basic_resource_units < character.livelihood_state.target_resource_units:
		result.append(_make_stimulus(
			&"issue_resource_bottleneck", &"resource_bottleneck", &"self_state", character.runtime_id,
			decision.primary_active_goal_runtime_id, &"planned", &"local_repair", 0,
			&"basic_resource_reserve_below_target", {
				"current_units": character.livelihood_state.basic_resource_units,
				"target_units": character.livelihood_state.target_resource_units,
			}
		))
	var current_location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	if (
		current_location != null
		and _challenge_by_location_definition_id.has(current_location.definition_id)
		and not decision.current_strategy_definition_id.is_empty()
		and decision.foreground_job_runtime_id <= 0
		and not _has_active_plan_step(decision.rolling_plan_steps)
	):
		var challenge: Dictionary = _challenge_by_location_definition_id[current_location.definition_id]
		if not _has_finished_challenge(decision.jobs, StringName(challenge["challenge_id"])):
			result.append(_make_stimulus(
				&"issue_wilderness_challenge", &"known_opportunity", &"location_state", character.runtime_id,
				decision.primary_active_goal_runtime_id, &"planned", &"local_repair", 0,
				&"known_wilderness_challenge_at_current_location", {
					"challenge_id": String(challenge["challenge_id"]),
					"difficulty": int(challenge["difficulty"]),
				}
			))
	if decision.current_strategy_definition_id.is_empty() or not _has_active_plan_step(decision.rolling_plan_steps):
		result.append(_make_stimulus(
			&"issue_no_valid_plan", &"development_bottleneck", &"periodic_check", character.runtime_id,
			0, &"planned", &"deep_replan", 0, &"no_current_strategy",
			{"has_strategy": not decision.current_strategy_definition_id.is_empty(), "plan_step_count": decision.rolling_plan_step_runtime_ids.size()}
		))
	if decision.primary_active_goal_runtime_id > 0:
		result.append(_make_stimulus(
			&"issue_cultivation_development", &"development_bottleneck", &"self_state", character.runtime_id,
			decision.primary_active_goal_runtime_id, &"free", &"continue_existing", 0, &"active_cultivation_goal",
			{"goal_runtime_id": decision.primary_active_goal_runtime_id}
		))
	var absolute_year_index: int = (date.jiazi_cycle - 1) * 60 + date.year_index
	var review_due: bool = (
		absolute_year_index > decision.next_life_review_year_index
		or (absolute_year_index == decision.next_life_review_year_index and date.month_sequence >= decision.next_life_review_month_sequence)
	)
	if review_due:
		result.append(_make_stimulus(
			&"issue_life_review_due", &"personal_desire", &"periodic_check", character.runtime_id,
			0, &"critical_timed", &"deep_replan", 0, &"scheduled_life_review_due",
			{"review_month_sequence": decision.next_life_review_month_sequence, "review_year_index": decision.next_life_review_year_index}
		))
	return result


func _make_stimulus(
	issue_type_id: StringName, category: StringName, source_kind: StringName, character_runtime_id: int,
	related_goal_runtime_id: int, priority_tier: StringName, planning_depth: StringName,
	pressure_delta: int, reason_code: StringName, evidence: Dictionary
) -> Variant:
	var stimulus := STIMULUS_SCRIPT.new()
	stimulus.issue_type_id = issue_type_id
	stimulus.category = category
	stimulus.source_kind = source_kind
	stimulus.subject_runtime_id = character_runtime_id
	stimulus.related_goal_runtime_id = related_goal_runtime_id
	stimulus.priority_tier = priority_tier
	stimulus.required_planning_depth = planning_depth
	stimulus.replanning_pressure_delta = pressure_delta
	stimulus.reason_code = reason_code
	stimulus.evidence = evidence
	return stimulus


func _active_issue_count(issues: Array) -> int:
	var result := 0
	for issue: Variant in issues:
		if issue.is_active():
			result += 1
	return result


func _has_active_plan_step(steps: Array) -> bool:
	for step: Variant in steps:
		if step.status in [&"planned", &"ready", &"in_progress", &"blocked"]:
			return true
	return false


func _increment_count(counts: Dictionary, key: String) -> void:
	counts[key] = int(counts.get(key, 0)) + 1


func _has_finished_challenge(jobs: Array, challenge_definition_id: StringName) -> bool:
	for job: Variant in jobs:
		if job.challenge_definition_id == challenge_definition_id and job.status in [&"succeeded", &"failed"]:
			return true
	return false
