class_name JobScheduler
extends RefCounted

const JOB_STATE_SCRIPT := preload("res://src/sim/state/characters/character_job_state.gd")
const TRACE_SCRIPT := preload("res://src/sim/state/world/perceptible_trace_state.gd")
const PERCEPTION_SCRIPT := preload("res://src/sim/cognition/perception_service.gd")
const RELATIONSHIP_STATE_SCRIPT := preload("res://src/sim/state/characters/character_relationship_state.gd")
const ITEM_STATE_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const ORGANIZATION_DECISION_SERVICE_SCRIPT := preload("res://src/sim/organizations/organization_decision_service.gd")
const ORGANIZATION_TASK_EXECUTION_SCRIPT := preload("res://src/sim/organizations/organization_task_execution_service.gd")
const CULTIVATION_PROGRESSION_SCRIPT := preload("res://src/sim/characters/cultivation_progression_service.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")
const LIFESPAN_SCRIPT := preload("res://src/sim/characters/lifespan_service.gd")
const DEATH_SCRIPT := preload("res://src/sim/characters/character_death_service.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")
const MINUTES_PER_STANDARD_DAY: int = 1440
const CULTIVATION_WORKLOAD: int = 30 * MINUTES_PER_STANDARD_DAY
const CULTIVATION_PROGRESS_GAIN: int = 208  # 每次修炼 Job 的修为增量（30天上限，120年锚点反推）
const MOVEMENT_DISTANCE_UNIT: int = 1000
const MOVEMENT_WORKLOAD_PER_DISTANCE_UNIT: int = 30 * MINUTES_PER_STANDARD_DAY
const RESOURCE_WORKLOAD: int = 15 * MINUTES_PER_STANDARD_DAY
const SOCIAL_WORKLOAD: int = 7 * MINUTES_PER_STANDARD_DAY
const INFORMATION_WORKLOAD: int = 10 * MINUTES_PER_STANDARD_DAY
const ROUTINE_WORKLOAD: int = 5 * MINUTES_PER_STANDARD_DAY

# 经济闭环（最小运行闭环）：消耗侧 + 采集回补。
# 数值锚点来自 economy_model/config/consumption.csv（标注"待定初值"），须经 1:1:1 行为诊断反复调参。
const RICE_PER_CULTIVATION: int = 60      # 每次修炼消耗的仙稻口粮（consumption.csv: rice_per_cultivation）
const GATHER_RICE_PER_ACTION: int = 30    # 每次采集获得的仙稻（consumption.csv 初值15，经 1:1:1 诊断调参上调以减少采集次数）

var _event_specs: Array[Dictionary] = []
var _challenge_by_id: Dictionary = {}
var _challenge_by_location_id: Dictionary = {}
var _chapter_technique_by_id: Dictionary = {}
var _item_definitions: Dictionary = {}
var _realm_rank: Dictionary = {}
var _organization_decisions: RefCounted
var _organization_tasks: RefCounted
var _cultivation_progression: RefCounted
var _stage_books: RefCounted
var _lifespan: RefCounted
var _death: RefCounted
var _perception: RefCounted


func _init(catalog: ConfigCatalog = null) -> void:
	if catalog == null:
		return
	_organization_decisions = ORGANIZATION_DECISION_SERVICE_SCRIPT.new(catalog)
	_organization_tasks = ORGANIZATION_TASK_EXECUTION_SCRIPT.new(catalog)
	_cultivation_progression = CULTIVATION_PROGRESSION_SCRIPT.new(catalog)
	_stage_books = STAGE_BOOK_SCRIPT.new(catalog)
	_lifespan = LIFESPAN_SCRIPT.new()
	_death = DEATH_SCRIPT.new()
	_perception = PERCEPTION_SCRIPT.new(catalog)
	for row: Dictionary in catalog.get_csv_rows(&"wilderness_challenges"):
		_challenge_by_id[StringName(row["challenge_id"])] = row
		_challenge_by_location_id[StringName(row["location_id"])] = row
	for row: Dictionary in catalog.get_csv_rows(&"realms"):
		_realm_rank[StringName(row["realm_id"])] = int(row["rank"])
	for row: Dictionary in catalog.get_csv_rows(&"item_definitions"):
		_item_definitions[StringName(row["item_id"])] = row
	var technique_by_id: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"technique_definitions"):
		technique_by_id[StringName(row["technique_id"])] = {
			"compatible_path_ids": _split_paths(String(row.get("compatible_path_ids", ""))),
			"realm_id": StringName(row.get("realm_id", "")),
		}
	for row: Dictionary in catalog.get_csv_rows(&"technique_chapters"):
		var technique: Dictionary = technique_by_id.get(StringName(row["technique_id"]), {})
		if not technique.is_empty():
			_chapter_technique_by_id[StringName(row["chapter_id"])] = technique


func execute(world_state: WorldState) -> Array[String]:
	_event_specs.clear()
	var errors: Array[String] = []
	if _lifespan != null:
		var lifespan_result: Dictionary = _lifespan.settle(world_state)
		errors.append_array(lifespan_result.get("errors", []))
		_event_specs.append_array(lifespan_result.get("event_specs", []))
	if _organization_decisions != null:
		errors.append_array(_organization_decisions.get_errors())
	if _organization_tasks != null:
		errors.append_array(_organization_tasks.get_errors())
	if _cultivation_progression != null:
		errors.append_array(_cultivation_progression.get_errors())
	var actor_ids: Array[int] = []
	var counts := {"completed": 0, "created": 0, "failed": 0, "interrupted": 0, "progressed": 0}
	for character_runtime_id: int in world_state.characters.get_runtime_ids():
		var character: Variant = world_state.characters.get_character(character_runtime_id)
		if character.life_state != &"alive":
			continue
		var decision: Variant = character.decision_state
		var changed := false
		var job: Variant = _foreground_job(decision)
		if job != null and job.status == &"running":
			# 6B.4：移动 Job 推进前先做局部修补（目标消失/目标漂移/路径失效）。
			var movable := true
			if job.job_type == &"move":
				movable = _repair_move_job(world_state, character, job)
				if not movable:
					counts["failed"] += 1
					changed = true
			if movable:
				if _advance_running_job(world_state, character, job):
					counts["progressed"] += 1
					changed = true
				if job.progress >= job.workload:
					if _complete_job(world_state, character, job):
						counts["completed"] += 1
					else:
						counts["failed"] += 1
					changed = true
				elif not _is_job_for_current_plan(decision, job) and job.interrupt_policy == &"immediate":
					_interrupt_job(decision, job, &"higher_priority_plan_replaced_step")
					counts["interrupted"] += 1
					changed = true
		if decision.foreground_job_runtime_id <= 0 and not _has_active_organization_task_commitment(decision):
			var perception_result: Dictionary = _maybe_create_perception_job(world_state, character, decision)
			errors.append_array(perception_result.get("errors", []))
			if bool(perception_result.get("created", false)):
				counts["created"] += 1
				changed = true
			else:
				var create_result: Dictionary = _create_job_for_current_step(world_state, character)
				errors.append_array(create_result.get("errors", []))
				if bool(create_result.get("created", false)):
					counts["created"] += 1
					changed = true
		if changed:
			actor_ids.append(character.runtime_id)
		decision.last_job_scheduler_explanation = _job_explanation(decision)
	if errors.is_empty() and not actor_ids.is_empty():
		_event_specs.append({
			"actor_ids": actor_ids,
			"event_type": &"character_jobs_batch_updated",
			"payload": {"counts": counts, "month_index": world_state.flow_state.month_index},
			"priority": 44,
			"result_code": &"character_jobs_updated",
		})
	if world_state != null and world_state.combat_service != null and world_state.combat_enabled:
		var combat_results: Array[Dictionary] = world_state.combat_service.process_all_combat_ticks(5)
		for result: Dictionary in combat_results:
			var fatal_ids: Array = result.get("fatal_runtime_ids", [])
			var winner_id := int(result.get("winner_runtime_id", 0))
			for fatal_id: Variant in fatal_ids:
				if _death != null:
					var death_result: Dictionary = _death.settle_death(world_state, int(fatal_id), &"combat_defeat", 0, winner_id)
					errors.append_array(death_result.get("errors", []))
					_event_specs.append_array(death_result.get("event_specs", []))
			_propagate_combat_rumor(world_state, result)
			_leave_combat_trace(world_state, result)
			_event_specs.append({
				"actor_ids": [int(result.get("winner_runtime_id", 0))],
				"event_type": &"combat_resolved",
				"payload": result,
				"priority": 41,
				"result_code": &"combat_finished",
			})
	for event_spec: Dictionary in _event_specs:
		var payload: Dictionary = event_spec.get("payload", {})
		if not payload.has("month_index"):
			payload["month_index"] = world_state.flow_state.month_index
		event_spec["payload"] = payload
	return errors


func _investigate_local_rumors(world_state: WorldState, character: Variant) -> void:
	# 调查：完成信息行为时，读取所在地传播场传闻并纳入认知（痕迹→见闻）
	if world_state == null or world_state.rumor_fields == null or character == null or character.life_state != &"alive":
		return
	var field: Variant = world_state.rumor_fields.get_field(character.location_runtime_id)
	if field == null:
		return
	var rumors: Array[Dictionary] = field.get_recent_rumors(3)
	for rumor: Dictionary in rumors:
		character.decision_state.cognition.hear_rumor(world_state, character.runtime_id, rumor)


# 批次5 / 5F：认知行为空闲钩子——角色所在地有未调查痕迹且疑心重 -> 调查痕迹（3 天）。
# 轻量启发式驱动（非完整规划链），保证感知行为真实发生、InfoItem 进入决策可读的认知。
func _maybe_create_perception_job(world_state: WorldState, character: Variant, decision: Variant) -> Dictionary:
	if world_state == null or world_state.traces == null or character == null or decision == null:
		return {"created": false, "errors": [] as Array[String]}
	if character.life_state != &"alive" or character.location_runtime_id <= 0:
		return {"created": false, "errors": [] as Array[String]}
	if character.decision_state == null or character.decision_state.personality == null:
		return {"created": false, "errors": [] as Array[String]}
	var effective: Dictionary = character.decision_state.personality.get_effective_values()
	var suspicion: float = float(effective.get("suspicion", 0))
	if suspicion < 75.0:
		return {"created": false, "errors": [] as Array[String]}
	var traces: Array = world_state.traces.get_traces_at_location(character.location_runtime_id)
	if traces.is_empty():
		return {"created": false, "errors": [] as Array[String]}
	traces.sort_custom(func(a: Variant, b: Variant) -> bool: return int(a.runtime_id) < int(b.runtime_id))
	var job := JOB_STATE_SCRIPT.new()
	job.runtime_id = world_state.allocate_runtime_id()
	job.job_type = &"investigate_trace"
	job.source_strategy_runtime_id = 0
	job.source_plan_step_runtime_id = 0
	job.target_item_runtime_id = int(traces[0].runtime_id)  # 复用目标物品字段存 trace_id
	job.status = &"running"
	job.workload = 3 * MINUTES_PER_STANDARD_DAY
	job.created_sim_tick = world_state.absolute_sim_tick
	job.started_sim_tick = world_state.absolute_sim_tick
	job.last_update_sim_tick = world_state.absolute_sim_tick
	job.expected_completion_sim_tick = world_state.absolute_sim_tick + job.workload
	job.interrupt_policy = &"checkpoint"
	job.origin_location_runtime_id = character.location_runtime_id
	job.revision = 1
	decision.jobs.append(job)
	decision.foreground_job_runtime_id = job.runtime_id
	decision.decision_state_version += 1
	return {"created": true, "errors": [] as Array[String]}


func _propagate_combat_rumor(world_state: WorldState, result: Dictionary) -> void:
	if world_state == null or world_state.rumor_fields == null:
		return
	var winner_id := int(result.get("winner_runtime_id", 0))
	var winner_char: Variant = world_state.characters.get_character(winner_id)
	if winner_char == null:
		return
	var field: Variant = world_state.rumor_fields.get_or_create_field(winner_char.location_runtime_id)
	# 传闻携带战利品物品信息：外界可得知"胜者获得了什么"
	var looted_item_id := 0
	var loot_results: Array = result.get("loot_results", [])
	if not loot_results.is_empty():
		var gained_ids: Array = loot_results[0].get("gained_ids", [])
		if not gained_ids.is_empty():
			looted_item_id = int(gained_ids[0])
	field.add_rumor(&"combat_resolved", winner_id, 0, looted_item_id, world_state.absolute_sim_tick, &"important",
		"战斗结束：%s 获胜，%d 名败者死亡" % [String(result.get("winner_name", "?")), (result.get("fatal_runtime_ids", []) as Array).size()])


# 批次5 / 5E：战斗在场地留下聚合痕迹（可调查信号，观察者按知识解释）。
func _leave_combat_trace(world_state: WorldState, result: Dictionary) -> void:
	if world_state == null or world_state.traces == null:
		return
	var winner_id := int(result.get("winner_runtime_id", 0))
	var winner_char: Variant = world_state.characters.get_character(winner_id)
	if winner_char == null or winner_char.location_runtime_id <= 0:
		return
	var trace: Variant = TRACE_SCRIPT.new()
	trace.runtime_id = world_state.allocate_runtime_id()
	trace.trace_kind = &"combat_trace"
	trace.location_runtime_id = int(winner_char.location_runtime_id)
	trace.carrier_kind = &"location"
	trace.carrier_runtime_id = int(winner_char.location_runtime_id)
	trace.signature = &"combat"
	trace.strength = 5
	trace.created_sim_tick = world_state.absolute_sim_tick
	trace.expires_sim_tick = world_state.absolute_sim_tick + 3 * 30 * 1440
	trace.summary = "此处发生过战斗"
	world_state.traces.add(trace)


func _has_active_organization_task_commitment(decision: Variant) -> bool:
	for commitment: Variant in decision.organization_task_commitments:
		if commitment.status == &"active":
			return true
	return false


func drain_domain_event_specs() -> Array[Dictionary]:
	var result: Array[Dictionary] = _event_specs.duplicate(true)
	_event_specs.clear()
	return result


func _advance_running_job(world_state: WorldState, character: Variant, job: Variant) -> bool:
	var elapsed: int = world_state.absolute_sim_tick - job.last_update_sim_tick
	if elapsed <= 0:
		return false
	var applied_work: int = mini(job.workload - job.progress, elapsed * job.effective_speed)
	job.progress += applied_work
	job.last_update_sim_tick = world_state.absolute_sim_tick
	job.revision += 1
	if job.job_type == &"cultivate":
		character.cultivation_state.total_training_sim_ticks += applied_work
		character.cultivation_state.state_version += 1
	elif job.job_type == &"move" and (job.travel_goal_x != job.travel_start_x or job.travel_goal_y != job.travel_start_y):
		# 6B.4：逐段移动——按进度沿路径推进亚格坐标（权威在途位置）。
		# 注意括号：and 优先级高于 or，缺括号会让非移动 Job 也误入本分支。
		var path := SGS.find_path_cached(Vector2i(job.travel_start_x, job.travel_start_y), Vector2i(job.travel_goal_x, job.travel_goal_y))
		var traveled_days := float(job.progress) / float(MINUTES_PER_STANDARD_DAY)
		var pos := SGS.path_position_at_days(path, traveled_days)
		if pos.x >= 0:
			character.subgrid_x = pos.x
			character.subgrid_y = pos.y
	return applied_work > 0


## 6B.4 移动局部修补：在途目标消失 / 目标漂移 / 路径失效时的确定性处置。
## 返回 true = Job 仍可继续推进；false = 已修补为终止（调用方不得再推进）。
## 正常情况下（目标健在、坐标一致、路径可达）本函数不产生任何状态变更。
func _repair_move_job(world_state: WorldState, character: Variant, job: Variant) -> bool:
	if job.target_location_runtime_id <= 0:
		return true
	var target: Variant = world_state.map_state.get_location(job.target_location_runtime_id)
	# ① 目标地点已消失：无法再抵达，回锚出发地点并判失败，交由下一轮重规划。
	if target == null:
		_abort_move_job(world_state, character, job, &"movement_target_location_missing")
		return false
	# ② 目标漂移：地点亚格坐标变动。以"当前在途位置"为新起点就地重定目标，
	#    已走过的路程已体现在人物当前亚格上，故进度从 0 重新起算，不丢不重。
	if job.travel_goal_x != target.subgrid_x or job.travel_goal_y != target.subgrid_y:
		job.travel_start_x = character.subgrid_x
		job.travel_start_y = character.subgrid_y
		job.travel_goal_x = target.subgrid_x
		job.travel_goal_y = target.subgrid_y
		job.workload = SGS.travel_workload_minutes(
			Vector2i(job.travel_start_x, job.travel_start_y),
			Vector2i(job.travel_goal_x, job.travel_goal_y)
		)
		job.progress = 0
		job.last_update_sim_tick = world_state.absolute_sim_tick
		job.expected_completion_sim_tick = world_state.absolute_sim_tick + job.workload
		job.result_code = &"movement_retargeted_to_moved_location"
		job.revision += 1
		return true
	# ③ 路径失效：先尝试以当前在途位置重规划；仍不可达才判失败。
	var here := Vector2i(character.subgrid_x, character.subgrid_y)
	var goal := Vector2i(job.travel_goal_x, job.travel_goal_y)
	if here == goal:
		return true
	if not SGS.find_path_cached(Vector2i(job.travel_start_x, job.travel_start_y), goal).is_empty():
		return true
	if SGS.find_path_cached(here, goal).is_empty():
		_abort_move_job(world_state, character, job, &"movement_path_unreachable")
		return false
	job.travel_start_x = here.x
	job.travel_start_y = here.y
	job.workload = SGS.travel_workload_minutes(here, goal)
	job.progress = 0
	job.last_update_sim_tick = world_state.absolute_sim_tick
	job.expected_completion_sim_tick = world_state.absolute_sim_tick + job.workload
	job.result_code = &"movement_repathed_from_current_subgrid"
	job.revision += 1
	return true


## 移动失败收尾：把人物亚格回锚到其权威所在地点（避免"地点在 A、亚格在半路"的不一致），
## 并让计划步骤转为 blocked，由下一轮决策重新规划。
func _abort_move_job(world_state: WorldState, character: Variant, job: Variant, reason_code: StringName) -> void:
	var here: Variant = world_state.map_state.get_location(character.location_runtime_id)
	if here != null:
		character.subgrid_x = here.subgrid_x
		character.subgrid_y = here.subgrid_y
	var decision: Variant = character.decision_state
	job.status = &"failed"
	job.result_code = reason_code
	job.interrupt_reason_code = reason_code
	job.revision += 1
	decision.foreground_job_runtime_id = 0
	var step: Variant = _find_step(decision, job.source_plan_step_runtime_id)
	if step != null:
		step.status = &"blocked"
		step.revision += 1
	for commitment: Variant in decision.commitments:
		if commitment.status == &"active" and commitment.plan_step_runtime_id == job.source_plan_step_runtime_id:
			commitment.status = &"released"
			commitment.revision += 1
	decision.decision_state_version += 1
	_event_specs.append({
		"actor_ids": [character.runtime_id],
		"event_type": &"character_movement_repair_failed",
		"payload": {
			"job_runtime_id": job.runtime_id,
			"target_location_runtime_id": job.target_location_runtime_id,
			"month_index": world_state.flow_state.month_index,
		},
		"priority": 44,
		"result_code": reason_code,
	})


func _complete_job(world_state: WorldState, character: Variant, job: Variant) -> bool:
	var decision: Variant = character.decision_state
	var succeeded := true
	match job.job_type:
		&"cultivate":
			character.cultivation_state.progress_to_next_realm = mini(10000, character.cultivation_state.progress_to_next_realm + CULTIVATION_PROGRESS_GAIN)
			# 经济闭环（最小运行闭环）：修炼消耗仙稻口粮，使稀缺信号可自然触发
			character.cultivation_state.immortal_rice_units = maxi(0, character.cultivation_state.immortal_rice_units - RICE_PER_CULTIVATION)
			character.cultivation_state.state_version += 1
			job.result_code = &"cultivation_cycle_completed"
		&"move":
			succeeded = world_state.move_character(character.runtime_id, job.target_location_runtime_id)
			if succeeded:
				var arrival_loc: Variant = world_state.map_state.get_location(job.target_location_runtime_id)
				if arrival_loc != null:
					character.subgrid_x = arrival_loc.subgrid_x
					character.subgrid_y = arrival_loc.subgrid_y
				_learn_arrival_surroundings(world_state, character)
			job.result_code = &"movement_completed" if succeeded else &"movement_target_invalid"
			if succeeded and job.source_organization_task_runtime_id > 0:
				var task_move_result: Dictionary = _organization_tasks.complete_task_job(world_state, character, job)
				succeeded = bool(task_move_result.get("succeeded", false))
				job.result_code = StringName(task_move_result.get("result_code", "task_movement_failed"))
				_event_specs.append_array(task_move_result.get("event_specs", []))
		&"recover":
			character.vital_state.injury_severity = 0
			character.vital_state.health = 100
			character.vital_state.state_version += 1
			_resolve_injury_issues(decision)
			job.result_code = &"recovery_completed"
		&"gather_resource":
			# 采集资源点：获得仙稻（基础资源已并入仙稻）
			character.cultivation_state.immortal_rice_units += GATHER_RICE_PER_ACTION
			character.livelihood_state.total_resource_units_gathered += GATHER_RICE_PER_ACTION
			character.livelihood_state.last_result_code = &"basic_resource_gathered"
			character.livelihood_state.version += 1
			_resolve_resource_issues(decision)
			job.result_code = &"basic_resource_gathered"
		&"socialize":
			_apply_social_result(world_state, character, job.target_character_runtime_id)
			job.result_code = &"social_interaction_completed"
		&"information":
			# 打听消息：几率获得世界流言/情报（真实信息产出，见 _apply_information_result）
			succeeded = _apply_information_result(world_state, character, job.target_character_runtime_id)
			job.result_code = &"information_action_completed"
		&"investigate_trace":
			if _perception != null:
				var invest_result: Dictionary = _perception.investigate_trace(world_state, character, int(job.target_item_runtime_id))
				succeeded = bool(invest_result.get("accepted", false))
				job.result_code = StringName("trace_investigated_%s" % String(invest_result.get("precision", "vague")) if bool(invest_result.get("accepted", false)) else "trace_investigation_failed")
				_event_specs.append_array(invest_result.get("event_specs", []))
			else:
				succeeded = false
				job.result_code = &"perception_service_missing"
		&"scan_storage":
			if _perception != null:
				var scan_result: Dictionary = _perception.scan_storage(world_state, character, int(job.target_character_runtime_id))
				succeeded = bool(scan_result.get("accepted", false))
				job.result_code = StringName("storage_scanned" if bool(scan_result.get("accepted", false)) else "storage_scan_failed")
				_event_specs.append_array(scan_result.get("event_specs", []))
			else:
				succeeded = false
				job.result_code = &"perception_service_missing"
		&"wilderness_challenge":
			var challenge_result: Dictionary = _resolve_wilderness_challenge(world_state, character, job)
			succeeded = bool(challenge_result["job_succeeded"])
			job.result_code = StringName(challenge_result["result_code"])
		&"organization_management":
			if _organization_decisions == null:
				succeeded = false
				job.result_code = &"organization_decision_service_missing"
			else:
				var activation: Dictionary = _organization_decisions.activate_after_management_job(
					world_state, job.source_organization_decision_runtime_id, character.runtime_id, job.runtime_id
				)
				succeeded = bool(activation.get("activated", false))
				job.result_code = &"organization_decision_activated" if succeeded else &"organization_decision_activation_failed"
				if succeeded:
					_event_specs.append({
						"actor_ids": [character.runtime_id],
						"event_type": &"organization_decision_activated",
						"payload": {
							"decision_runtime_id": job.source_organization_decision_runtime_id,
							"management_job_runtime_id": job.runtime_id,
							"month_index": world_state.flow_state.month_index,
						},
						"priority": 43,
						"result_code": &"organization_decision_active",
					})
		&"organization_task_pickup", &"organization_task_deliver":
			var task_result: Dictionary = _organization_tasks.complete_task_job(world_state, character, job)
			succeeded = bool(task_result.get("succeeded", false))
			job.result_code = StringName(task_result.get("result_code", "organization_task_job_failed"))
			_event_specs.append_array(task_result.get("event_specs", []))
		&"study_technique", &"write_technique", &"substage_breakthrough", &"realm_breakthrough":
			var growth_result: Dictionary = _cultivation_progression.complete_growth_job(world_state, character, job)
			succeeded = bool(growth_result.get("succeeded", false))
			job.result_code = StringName(growth_result.get("result_code", "growth_job_failed"))
			_event_specs.append_array(growth_result.get("event_specs", []))
	job.status = &"succeeded" if succeeded else &"failed"
	job.revision += 1
	decision.foreground_job_runtime_id = 0
	var step: Variant = _find_step(decision, job.source_plan_step_runtime_id)
	if step != null:
		step.status = &"ready" if job.is_fallback and succeeded else (&"completed" if succeeded else &"blocked")
		step.revision += 1
	for commitment: Variant in decision.commitments:
		if commitment.status == &"active" and commitment.plan_step_runtime_id == job.source_plan_step_runtime_id:
			if not job.is_fallback:
				commitment.status = &"fulfilled" if succeeded else &"released"
			commitment.revision += 1
	return succeeded


func _interrupt_job(decision: Variant, job: Variant, reason_code: StringName) -> void:
	job.status = &"interrupted"
	job.interrupt_reason_code = reason_code
	job.progress = int(job.progress * job.progress_retention_percent / 100.0)
	job.revision += 1
	decision.foreground_job_runtime_id = 0


func _create_job_for_current_step(world_state: WorldState, character: Variant) -> Dictionary:
	var decision: Variant = character.decision_state
	var step: Variant = _current_ready_step(decision)
	if step == null:
		return {"created": false, "errors": []}
	var job_type: StringName = &""
	var workload := 0
	var target_location_runtime_id := 0
	var route_runtime_id := 0
	var target_character_runtime_id := 0
	var is_fallback := false
	var fallback_reason_code: StringName = &""
	match step.step_kind:
		&"cultivate":
			job_type = &"cultivate"
			workload = CULTIVATION_WORKLOAD
		&"move_explore":
			var movement: Dictionary = _select_movement_target(world_state, character)
			if movement.is_empty():
				return {"created": false, "errors": []}
			job_type = &"move"
			target_location_runtime_id = int(movement["target_location_runtime_id"])
			route_runtime_id = int(movement["route_runtime_id"])
			workload = maxi(1, ceili(
				float(movement["distance"]) * MOVEMENT_WORKLOAD_PER_DISTANCE_UNIT / MOVEMENT_DISTANCE_UNIT
			))
		&"move_resource":
			var resource_movement: Dictionary = _select_resource_movement(world_state, character)
			if resource_movement.is_empty():
				# 无已知资源路径：改为打听消息（真实信息产出），而非空转
				job_type = &"information"
				workload = INFORMATION_WORKLOAD
				is_fallback = true
				fallback_reason_code = &"no_known_resource_path"
			else:
				job_type = &"move"
				target_location_runtime_id = int(resource_movement["target_location_runtime_id"])
				route_runtime_id = int(resource_movement["route_runtime_id"])
				workload = maxi(1, ceili(float(resource_movement["distance"]) * MOVEMENT_WORKLOAD_PER_DISTANCE_UNIT / MOVEMENT_DISTANCE_UNIT))
		&"recover":
			job_type = &"recover"
			workload = maxi(MINUTES_PER_STANDARD_DAY, character.vital_state.injury_severity * MINUTES_PER_STANDARD_DAY)
		&"gather_resource":
			var current_location: Variant = world_state.map_state.get_location(character.location_runtime_id)
			if current_location == null or current_location.location_type != &"resource_site":
				# 不在资源点：改为打听消息（真实信息产出）
				job_type = &"information"
				workload = INFORMATION_WORKLOAD
				is_fallback = true
				fallback_reason_code = &"resource_site_unavailable"
			else:
				job_type = &"gather_resource"
				workload = RESOURCE_WORKLOAD
		&"mentor":
			target_character_runtime_id = _select_colocated_character(character, world_state)
			if target_character_runtime_id <= 0:
				# 没有社交对象：主动移动去寻找他处人物，而非原地空转
				var social_movement: Dictionary = _select_social_movement(world_state, character)
				if not social_movement.is_empty():
					job_type = &"move"
					target_location_runtime_id = int(social_movement["target_location_runtime_id"])
					route_runtime_id = int(social_movement["route_runtime_id"])
					workload = maxi(1, ceili(float(social_movement["distance"]) * MOVEMENT_WORKLOAD_PER_DISTANCE_UNIT / MOVEMENT_DISTANCE_UNIT))
					is_fallback = true
					fallback_reason_code = &"seeking_social_target"
				else:
					# 彻底无人可社交时，轮换多种生活行为，避免单一机械空转
					var fallback_index: int = (character.runtime_id + decision.jobs.size()) % 3
					match fallback_index:
						1:
							job_type = &"cultivate"
							workload = CULTIVATION_WORKLOAD
						2:
							job_type = &"recover"
							workload = maxi(MINUTES_PER_STANDARD_DAY, character.vital_state.injury_severity * MINUTES_PER_STANDARD_DAY)
						_:
							job_type = &"information"
							workload = INFORMATION_WORKLOAD
					is_fallback = true
					fallback_reason_code = &"no_social_target_anywhere"
			else:
				job_type = &"socialize"
				workload = SOCIAL_WORKLOAD
		&"study":
			job_type = &"information"
			workload = INFORMATION_WORKLOAD
			target_character_runtime_id = _select_colocated_character(character, world_state)
		&"maintain":
			# 维持步骤（防御残留）：改为打听消息（真实信息产出）
			job_type = &"information"
			workload = INFORMATION_WORKLOAD
			is_fallback = true
			fallback_reason_code = &"maintain_legacy_step"
		&"organization_support":
			# 组织事务步骤（无专门实现）：改为打听消息（真实信息产出）
			job_type = &"information"
			workload = INFORMATION_WORKLOAD
			is_fallback = true
			fallback_reason_code = &"organization_job_not_implemented"
		&"attempt_challenge":
			var location: Variant = world_state.map_state.get_location(character.location_runtime_id)
			var challenge: Dictionary = {} if location == null else _challenge_by_location_id.get(location.definition_id, {})
			if challenge.is_empty():
				job_type = &"information"
				workload = INFORMATION_WORKLOAD
				is_fallback = true
				fallback_reason_code = &"challenge_no_longer_available"
			else:
				job_type = &"wilderness_challenge"
				workload = int(challenge["workload_days"]) * MINUTES_PER_STANDARD_DAY
		&"substage_breakthrough":
			var pill_id := _find_owned_item_id(world_state, character, &"item_breakthrough_pill")
			if pill_id <= 0:
				return {"created": false, "errors": []}
			var substage_result: Dictionary = _cultivation_progression.start_substage_breakthrough(world_state, character.runtime_id, pill_id)
			if bool(substage_result.get("accepted", false)):
				_link_started_job(character, step)
				return {"created": true, "errors": [], "job_runtime_id": int(substage_result.get("job_runtime_id", 0))}
			return {"created": false, "errors": []}
		&"realm_breakthrough":
			var core_id := _find_owned_item_id(world_state, character, &"item_realm_core")
			if core_id <= 0:
				return {"created": false, "errors": []}
			var realm_result: Dictionary = _cultivation_progression.start_realm_breakthrough(world_state, character.runtime_id, core_id)
			if bool(realm_result.get("accepted", false)):
				_link_started_job(character, step)
				return {"created": true, "errors": [], "job_runtime_id": int(realm_result.get("job_runtime_id", 0))}
			return {"created": false, "errors": []}
		&"study_technique":
			var study_target: Dictionary = _select_study_target(world_state, character)
			if study_target.is_empty():
				return {"created": false, "errors": []}
			var study_result: Dictionary = _cultivation_progression.start_study(
				world_state, character.runtime_id, int(study_target["item_runtime_id"]), StringName(study_target["chapter_id"])
			)
			if bool(study_result.get("accepted", false)):
				_link_started_job(character, step)
				return {"created": true, "errors": [], "job_runtime_id": int(study_result.get("job_runtime_id", 0))}
			return {"created": false, "errors": []}
		&"move_base":
			var base_movement: Dictionary = _select_base_movement(world_state, character)
			if base_movement.is_empty():
				return {"created": false, "errors": []}
			job_type = &"move"
			target_location_runtime_id = int(base_movement["target_location_runtime_id"])
			route_runtime_id = int(base_movement["route_runtime_id"])
			workload = maxi(1, ceili(float(base_movement["distance"]) * MOVEMENT_WORKLOAD_PER_DISTANCE_UNIT / MOVEMENT_DISTANCE_UNIT))
		&"move_hunt":
			var hunt_movement: Dictionary = _select_hunt_movement(world_state, character)
			if hunt_movement.is_empty():
				return {"created": false, "errors": []}
			job_type = &"move"
			target_location_runtime_id = int(hunt_movement["target_location_runtime_id"])
			route_runtime_id = int(hunt_movement["route_runtime_id"])
			workload = maxi(1, ceili(float(hunt_movement["distance"]) * MOVEMENT_WORKLOAD_PER_DISTANCE_UNIT / MOVEMENT_DISTANCE_UNIT))
		_:
			return {"created": false, "errors": []}
	# 6B.4：移动 Job 的工作量改用亚格路径耗时（6 日/亚格基准，对角 √2），与"距离=时间"不变量一致。
	# 换算统一走 SGS.travel_workload_minutes（唯一权威），不再各处复算 route.distance。
	if job_type == &"move" and target_location_runtime_id > 0:
		var tloc: Variant = world_state.map_state.get_location(target_location_runtime_id)
		if tloc != null:
			workload = SGS.travel_workload_minutes(
				Vector2i(character.subgrid_x, character.subgrid_y),
				Vector2i(tloc.subgrid_x, tloc.subgrid_y)
			)
	var job := JOB_STATE_SCRIPT.new()
	job.runtime_id = world_state.allocate_runtime_id()
	job.job_type = job_type
	job.source_strategy_runtime_id = step.strategy_runtime_id
	job.source_plan_step_runtime_id = step.runtime_id
	job.status = &"running"
	job.workload = workload
	job.created_sim_tick = world_state.absolute_sim_tick
	job.started_sim_tick = world_state.absolute_sim_tick
	job.last_update_sim_tick = world_state.absolute_sim_tick
	job.expected_completion_sim_tick = world_state.absolute_sim_tick + workload
	job.origin_location_runtime_id = character.location_runtime_id
	job.target_location_runtime_id = target_location_runtime_id
	job.route_runtime_id = route_runtime_id
	job.target_character_runtime_id = target_character_runtime_id
	# 6B.4：记录移动路径起止亚格（确定性可据起止点重算路径，无需存档整条路径）。
	if job_type == &"move" and target_location_runtime_id > 0:
		var tloc2: Variant = world_state.map_state.get_location(target_location_runtime_id)
		if tloc2 != null:
			job.travel_start_x = character.subgrid_x
			job.travel_start_y = character.subgrid_y
			job.travel_goal_x = tloc2.subgrid_x
			job.travel_goal_y = tloc2.subgrid_y
			job.expected_completion_sim_tick = world_state.absolute_sim_tick + job.workload
	job.is_fallback = is_fallback
	job.fallback_reason_code = fallback_reason_code
	if job_type == &"wilderness_challenge":
		var challenge: Dictionary = _challenge_by_location_id.get(world_state.map_state.get_location(character.location_runtime_id).definition_id, {})
		job.challenge_definition_id = StringName(challenge.get("challenge_id", ""))
	decision.jobs.append(job)
	decision.foreground_job_runtime_id = job.runtime_id
	step.status = &"in_progress"
	step.revision += 1
	decision.decision_state_version += 1
	return {"created": true, "errors": [], "job": job}


func _select_movement_target(world_state: WorldState, character: Variant) -> Dictionary:
	var location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	if location == null:
		return {}
	var route_ids: Array[int] = location.route_runtime_ids.duplicate()
	route_ids.sort()
	var candidates: Array[Dictionary] = []
	for route_runtime_id: int in route_ids:
		if not character.decision_state.cognition.known_route_runtime_ids.has(route_runtime_id):
			continue
		var route: Variant = world_state.map_state.get_route(route_runtime_id)
		var target_id: int = route.to_location_runtime_id if route.from_location_runtime_id == character.location_runtime_id else route.from_location_runtime_id
		if character.decision_state.cognition.known_location_runtime_ids.has(target_id):
			candidates.append({"distance": route.distance, "route_runtime_id": route.runtime_id, "target_location_runtime_id": target_id})
	if candidates.is_empty():
		return {}
	var visited_locations: Dictionary = {character.location_runtime_id: true}
	var previous_location_runtime_id := 0
	for previous_job: Variant in character.decision_state.jobs:
		if previous_job.job_type != &"move" or previous_job.status != &"succeeded":
			continue
		visited_locations[previous_job.origin_location_runtime_id] = true
		visited_locations[previous_job.target_location_runtime_id] = true
		previous_location_runtime_id = previous_job.origin_location_runtime_id
	for candidate: Dictionary in candidates:
		if not visited_locations.has(int(candidate["target_location_runtime_id"])):
			return candidate
	for candidate: Dictionary in candidates:
		if int(candidate["target_location_runtime_id"]) != previous_location_runtime_id:
			return candidate
	return candidates[0]


func _learn_arrival_surroundings(world_state: WorldState, character: Variant) -> void:
	var cognition: Variant = character.decision_state.cognition
	var location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	if location == null:
		return
	var before: String = JSON.stringify(cognition.to_canonical_dict())
	cognition.add_known_location(location.runtime_id)
	cognition.add_known_cell(location.cell_runtime_id)
	for colocated_id: int in world_state.characters.get_runtime_ids_at_location(location.runtime_id):
		cognition.add_known_character(colocated_id)
	for route_runtime_id: int in location.route_runtime_ids:
		var route: Variant = world_state.map_state.get_route(route_runtime_id)
		if route == null:
			continue
		cognition.add_known_route(route.runtime_id)
		var other_location_id: int = route.to_location_runtime_id if route.from_location_runtime_id == location.runtime_id else route.from_location_runtime_id
		cognition.add_known_location(other_location_id)
		var other_location: Variant = world_state.map_state.get_location(other_location_id)
		if other_location != null:
			cognition.add_known_cell(other_location.cell_runtime_id)
	if JSON.stringify(cognition.to_canonical_dict()) != before:
		cognition.version += 1


func _select_resource_movement(world_state: WorldState, character: Variant) -> Dictionary:
	var cognition: Variant = character.decision_state.cognition
	var resource_targets: Dictionary = {}
	for location_runtime_id: int in cognition.known_location_runtime_ids:
		var location: Variant = world_state.map_state.get_location(location_runtime_id)
		if location != null and location.location_type == &"resource_site":
			resource_targets[location_runtime_id] = true
	if resource_targets.has(character.location_runtime_id):
		return {}
	var pending: Array[Dictionary] = [{"first_route": 0, "location": character.location_runtime_id}]
	var visited: Dictionary = {character.location_runtime_id: true}
	while not pending.is_empty():
		var entry: Dictionary = pending.pop_front()
		var location: Variant = world_state.map_state.get_location(int(entry["location"]))
		if location == null:
			continue
		var route_ids: Array[int] = location.route_runtime_ids.duplicate()
		route_ids.sort()
		for route_runtime_id: int in route_ids:
			if not cognition.known_route_runtime_ids.has(route_runtime_id):
				continue
			var route: Variant = world_state.map_state.get_route(route_runtime_id)
			var neighbor: int = route.to_location_runtime_id if route.from_location_runtime_id == location.runtime_id else route.from_location_runtime_id
			if visited.has(neighbor) or not cognition.known_location_runtime_ids.has(neighbor):
				continue
			visited[neighbor] = true
			var first_route: int = route_runtime_id if int(entry["first_route"]) == 0 else int(entry["first_route"])
			if resource_targets.has(neighbor):
				var first: Variant = world_state.map_state.get_route(first_route)
				var next_location: int = first.to_location_runtime_id if first.from_location_runtime_id == character.location_runtime_id else first.from_location_runtime_id
				return {"distance": first.distance, "route_runtime_id": first.runtime_id, "target_location_runtime_id": next_location}
			pending.append({"first_route": first_route, "location": neighbor})
	return {}


func _select_hunt_movement(world_state: WorldState, character: Variant) -> Dictionary:
	# 追猎定向移动：前往活跃追猎议题所指的持有者所在地点。
	# 直达路线优先；否则选"朝目标方向最近"的已知路线，逐步接近未知地点。
	for issue: Variant in character.decision_state.issues:
		if issue.issue_type_id != &"issue_plunder_pursuit" or not issue.is_active():
			continue
		var target_location_id := int(issue.evidence.get("holder_location_runtime_id", 0))
		if target_location_id <= 0 or target_location_id == character.location_runtime_id:
			continue
		var location: Variant = world_state.map_state.get_location(character.location_runtime_id)
		if location == null:
			continue
		var route_ids: Array[int] = location.route_runtime_ids.duplicate()
		route_ids.sort()
		# 1) 直达目标地点
		for route_runtime_id: int in route_ids:
			if not character.decision_state.cognition.known_route_runtime_ids.has(route_runtime_id):
				continue
			var route: Variant = world_state.map_state.get_route(route_runtime_id)
			if route == null:
				continue
			var other_id: int = route.to_location_runtime_id if route.from_location_runtime_id == character.location_runtime_id else route.from_location_runtime_id
			if other_id == target_location_id:
				return {"distance": route.distance, "route_runtime_id": route.runtime_id, "target_location_runtime_id": target_location_id}
		# 2) 启发式：朝目标方向最近的已知路线（需要目标格子坐标）
		var target_location: Variant = world_state.map_state.get_location(target_location_id)
		if target_location == null:
			return {}
		var target_cell: Variant = world_state.map_state.get_cell(target_location.cell_runtime_id)
		if target_cell == null:
			return {}
		var current_cell: Variant = world_state.map_state.get_cell(location.cell_runtime_id)
		if current_cell == null:
			return {}
		var best: Dictionary = {}
		var best_score := 0
		for route_runtime_id: int in route_ids:
			if not character.decision_state.cognition.known_route_runtime_ids.has(route_runtime_id):
				continue
			var route: Variant = world_state.map_state.get_route(route_runtime_id)
			if route == null:
				continue
			var other_id: int = route.to_location_runtime_id if route.from_location_runtime_id == character.location_runtime_id else route.from_location_runtime_id
			var other_location: Variant = world_state.map_state.get_location(other_id)
			if other_location == null:
				continue
			var other_cell: Variant = world_state.map_state.get_cell(other_location.cell_runtime_id)
			if other_cell == null:
				continue
			var before_distance: int = absi(int(target_cell.x) - int(current_cell.x)) + absi(int(target_cell.y) - int(current_cell.y))
			var after_distance: int = absi(int(target_cell.x) - int(other_cell.x)) + absi(int(target_cell.y) - int(other_cell.y))
			var score := before_distance - after_distance
			if score > best_score:
				best_score = score
				best = {"distance": route.distance, "route_runtime_id": route.runtime_id, "target_location_runtime_id": other_id}
		return best
	return {}


func _select_base_movement(world_state: WorldState, character: Variant) -> Dictionary:
	# 返回宗门基地：选择一条已知路线通往宗门基地所在位置
	if character.organization_runtime_id <= 0:
		return {}
	var organization: Variant = world_state.organizations.get_organization(character.organization_runtime_id)
	if organization == null:
		return {}
	var base_location_id: int = organization.base_location_runtime_id
	var location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	if location == null or location.runtime_id == base_location_id:
		return {}
	var route_ids: Array[int] = location.route_runtime_ids.duplicate()
	route_ids.sort()
	for route_runtime_id: int in route_ids:
		if not character.decision_state.cognition.known_route_runtime_ids.has(route_runtime_id):
			continue
		var route: Variant = world_state.map_state.get_route(route_runtime_id)
		if route == null:
			continue
		var target_id: int = route.to_location_runtime_id if route.from_location_runtime_id == character.location_runtime_id else route.from_location_runtime_id
		if target_id == base_location_id and character.decision_state.cognition.known_location_runtime_ids.has(base_location_id):
			return {"distance": route.distance, "route_runtime_id": route.runtime_id, "target_location_runtime_id": base_location_id}
	return {}


func _select_study_target(world_state: WorldState, character: Variant) -> Dictionary:
	# 按实体访问语义选择确定性最早的可研读功法书。
	var current_stage_target: Dictionary = _stage_books.select_accessible_missing_current_stage_book(world_state, character)
	if not current_stage_target.is_empty():
		return current_stage_target
	for raw_item: Dictionary in world_state.items.to_canonical_array():
		var item: Variant = world_state.items.get_item(int(raw_item["runtime_id"]))
		if not _item_accessible(world_state, character, item):
			continue
		if item.reserved_trade_runtime_id > 0 or item.reserved_job_runtime_id > 0 or item.content_chapter_ids.is_empty():
			continue
		for chapter_id: StringName in item.content_chapter_ids:
			if character.cultivation_state.mastered_chapter_ids.has(chapter_id):
				continue
			if not _technique_compatible(chapter_id, character.path_definition_id, character.realm_definition_id):
				continue
			return {"item_runtime_id": item.runtime_id, "chapter_id": chapter_id}
	return {}


func _technique_compatible(chapter_id: StringName, path_id: StringName, realm_id: StringName) -> bool:
	var technique: Dictionary = _chapter_technique_by_id.get(chapter_id, {})
	if technique.is_empty():
		return false
	if not (technique.get("compatible_path_ids") as Array[StringName]).has(path_id):
		return false
	var required_rank := int(_realm_rank.get(StringName(technique.get("realm_id", "")), 99))
	var character_rank := int(_realm_rank.get(realm_id, 0))
	return required_rank <= character_rank


func _item_accessible(world_state: WorldState, character: Variant, item: Variant) -> bool:
	if item.owner_character_runtime_id == character.runtime_id or item.location_runtime_id == character.location_runtime_id:
		return true
	if item.container_item_runtime_id > 0:
		var container: Variant = world_state.items.get_item(item.container_item_runtime_id)
		return container != null and (
			container.owner_character_runtime_id == character.runtime_id
			or container.location_runtime_id == character.location_runtime_id
		)
	return false


func _split_paths(value: String) -> Array[StringName]:
	var result: Array[StringName] = []
	for part: String in value.split("|", false):
		result.append(StringName(part))
	return result


func _find_owned_item_id(world_state: WorldState, character: Variant, definition_id: StringName) -> int:
	for item: Variant in world_state.items.get_items_owned_by(character.runtime_id):
		if item.definition_id == definition_id:
			return item.runtime_id
	return 0


func _link_started_job(character: Variant, step: Variant) -> void:
	var decision: Variant = character.decision_state
	for job: Variant in decision.jobs:
		if job.runtime_id == decision.foreground_job_runtime_id:
			job.source_plan_step_runtime_id = step.runtime_id
			job.source_strategy_runtime_id = step.strategy_runtime_id
			break


func _select_colocated_character(character: Variant, world_state: WorldState) -> int:
	for runtime_id: int in world_state.characters.get_runtime_ids_at_location(character.location_runtime_id):
		if runtime_id != character.runtime_id and character.decision_state.cognition.known_character_runtime_ids.has(runtime_id):
			return runtime_id
	return 0


func _select_social_movement(world_state: WorldState, character: Variant) -> Dictionary:
	# 找一个"有其他活人且可通过已知路线到达"的地点作为社交目的地
	var current_location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	if current_location == null:
		return {}
	var route_ids: Array[int] = current_location.route_runtime_ids.duplicate()
	route_ids.sort()
	for route_runtime_id: int in route_ids:
		if not character.decision_state.cognition.known_route_runtime_ids.has(route_runtime_id):
			continue
		var route: Variant = world_state.map_state.get_route(route_runtime_id)
		if route == null:
			continue
		var target_id: int = route.to_location_runtime_id if route.from_location_runtime_id == character.location_runtime_id else route.from_location_runtime_id
		if not character.decision_state.cognition.known_location_runtime_ids.has(target_id):
			continue
		var has_people := false
		for other_id: int in world_state.characters.get_runtime_ids_at_location(target_id):
			if other_id != character.runtime_id:
				has_people = true
				break
		if has_people:
			return {"distance": route.distance, "route_runtime_id": route.runtime_id, "target_location_runtime_id": target_id}
	return {}


func _apply_social_result(world_state: WorldState, character: Variant, target_runtime_id: int) -> void:
	var relationship: Variant = null
	for existing: Variant in character.decision_state.relationships:
		if existing.target_kind == &"character" and existing.target_runtime_id == target_runtime_id:
			relationship = existing
			break
	if relationship == null:
		relationship = RELATIONSHIP_STATE_SCRIPT.new()
		relationship.runtime_id = world_state.allocate_runtime_id()
		relationship.target_kind = &"character"
		relationship.target_runtime_id = target_runtime_id
		character.decision_state.relationships.append(relationship)
	relationship.trust = mini(100, relationship.trust + 2)
	relationship.closeness = mini(100, relationship.closeness + 2)
	relationship.respect = mini(100, relationship.respect + 1)
	character.livelihood_state.social_interaction_count += 1
	character.livelihood_state.last_result_code = &"social_interaction_completed"
	character.livelihood_state.version += 1


func _apply_information_result(world_state: WorldState, character: Variant, target_runtime_id: int) -> bool:
	# 打听消息：从所在地传播场打探流言（真实信息产出）
	# 结果：50% 几率获得一条流言（进见闻）；若传播场有物品传闻，额外 15% 几率获得具体情报（谁在某地有某物 → 追猎线索）
	if world_state == null or character == null:
		return false
	var gained := false
	var field: Variant = world_state.rumor_fields.get_field(character.location_runtime_id)
	if field != null:
		var rumors: Array[Dictionary] = field.get_recent_rumors(4)
		var rumor_roll: int = world_state.draw_random_u32(&"combat_initiation") % 100
		if rumor_roll < 50 and not rumors.is_empty():
			var rumor: Dictionary = rumors[rumor_roll % rumors.size()]
			character.decision_state.cognition.hear_rumor(world_state, character.runtime_id, rumor)
			gained = true
		# 具体情报：从传播场提取"谁持有某物"线索（与追猎/抢夺联动）
		var intel_roll: int = world_state.draw_random_u32(&"combat_initiation") % 100
		if intel_roll < 15:
			for candidate: Dictionary in rumors:
				var item_id := int(candidate.get("item_id", 0))
				if item_id <= 0:
					continue
				var item: Variant = world_state.items.get_item(item_id)
				if item == null:
					continue
				# 情报进入认知：人物知道"某人持有某物"（后续追猎议题可据此生成）
				character.knowledge_state.gain_knowledge(
					&"item", item.definition_id, character.knowledge_state.LEVEL_HEARD, &"intel", world_state.absolute_sim_tick
				)
				gained = true
				break
	character.livelihood_state.information_action_count += 1
	character.livelihood_state.last_result_code = &"information_action_completed"
	character.livelihood_state.version += 1
	return gained


func _resolve_resource_issues(decision: Variant) -> void:
	for issue: Variant in decision.issues:
		if issue.issue_type_id == &"issue_resource_bottleneck" and issue.is_active():
			issue.status = &"resolved"
			issue.close_reason_code = &"resource_target_reached"


func _resolve_wilderness_challenge(world_state: WorldState, character: Variant, job: Variant) -> Dictionary:
	var challenge: Dictionary = _challenge_by_id.get(job.challenge_definition_id, {})
	if challenge.is_empty():
		job.resolution_audit = {"error": "challenge_definition_missing"}
		return {"job_succeeded": false, "result_code": &"challenge_definition_missing"}
	var rank: int = int(_realm_rank.get(character.realm_definition_id, 1))
	var power: int = rank * 15 + int(character.vital_state.health / 5) - int(character.vital_state.injury_severity / 5)
	var difficulty: int = int(challenge["difficulty"])
	var risk_taking: int = int(character.decision_state.personality.get_effective_values()["risk_taking"])
	var input_health: int = character.vital_state.health
	var input_injury_severity: int = character.vital_state.injury_severity
	var draw_before: int = world_state.random_streams.get_draw_count(&"wilderness_challenge")
	var result_code: StringName
	var created_item_ids: Array[int] = []
	var dropped_item_ids: Array[int] = []
	var combat_summary: Dictionary = {}
	# 批次7：挑战点并入战斗实例——评估通过则与挑战 NPC 真实对战（技能/GCD/蓝耗/效果统一结算）
	if power < difficulty and risk_taking < int(challenge["retreat_threshold"]):
		result_code = &"challenge_retreated"
	else:
		var npc: Dictionary = _build_challenge_npc(world_state, challenge)
		var raw_roll := int(world_state.draw_random_u32(&"wilderness_challenge") % 100)  # 保留原审计随机流（进入战斗前的判定）
		if not npc.is_empty() and world_state.combat_service != null:
			var result: Dictionary = world_state.combat_service.resolve_challenge_combat(character.runtime_id, npc, world_state)
			combat_summary = result
			var winner_id := int(result.get("winner_runtime_id", 0))
			var fatal_ids: Array = result.get("fatal_runtime_ids", [])
			if winner_id == character.runtime_id:
				result_code = &"challenge_victory"
				var item := ITEM_STATE_SCRIPT.new()
				item.runtime_id = world_state.allocate_runtime_id()
				item.definition_id = StringName(challenge["reward_item_id"])
				item.quantity = int(challenge["reward_quantity"])
				item.owner_character_runtime_id = character.runtime_id
				item.claimant_kind = &"character"
				item.claimant_runtime_id = character.runtime_id
				var item_definition: Dictionary = _item_definitions.get(item.definition_id, {})
				item.is_stackable = bool(item_definition.get("is_stackable", false))
				item.max_stack = int(item_definition.get("max_stack", 1))
				item.container_capacity = int(item_definition.get("container_capacity", 0))
				for raw_chapter: Variant in item_definition.get("content_chapter_ids", []):
					item.content_chapter_ids.append(StringName(raw_chapter))
				item.source_challenge_definition_id = job.challenge_definition_id
				item.created_sim_tick = world_state.absolute_sim_tick
				world_state.items.add(item)
				created_item_ids.append(item.runtime_id)
			elif fatal_ids.has(character.runtime_id):
				result_code = &"challenge_failed_dead"
				var death_result: Dictionary = _death.settle_death(world_state, character.runtime_id, &"wilderness_challenge_fatal", job.runtime_id)
				dropped_item_ids.assign(death_result.get("dropped_item_runtime_ids", []))
				_event_specs.append_array(death_result.get("event_specs", []))
			elif _combat_log_retreated(result.get("log", []), character.runtime_id):
				result_code = &"challenge_retreated"
			else:
				result_code = &"challenge_failed_injured"
				# 战斗结算已回写伤势（_finish 减 health 30 / injury+40），此处按挑战表再补一档伤
				var severity: int = int(challenge["injury_severity"])
				character.vital_state.health = maxi(1, character.vital_state.health - maxi(0, severity - 30))
				character.vital_state.injury_severity = mini(100, maxi(character.vital_state.injury_severity, severity))
				character.vital_state.state_version += 1
		else:
			# 兜底（正常流程不会走到）：防御 NPC 缺失时退回原骰子结算
			if power + int(raw_roll / 2) >= difficulty + 25:
				result_code = &"challenge_victory"
			elif raw_roll < int(challenge["min_fatal_roll"]):
				result_code = &"challenge_failed_dead"
				var death_result: Dictionary = _death.settle_death(world_state, character.runtime_id, &"wilderness_challenge_fatal", job.runtime_id)
				dropped_item_ids.assign(death_result.get("dropped_item_runtime_ids", []))
				_event_specs.append_array(death_result.get("event_specs", []))
			else:
				result_code = &"challenge_failed_injured"
				var severity: int = int(challenge["injury_severity"])
				character.vital_state.health = maxi(1, character.vital_state.health - severity)
				character.vital_state.injury_severity = maxi(character.vital_state.injury_severity, severity)
				character.vital_state.state_version += 1
	_resolve_challenge_issues(character.decision_state)
	var audit := {
		"challenge_definition_id": String(job.challenge_definition_id),
		"combat_winner_runtime_id": int(combat_summary.get("winner_runtime_id", 0)),
		"combat_tick_count": int(combat_summary.get("tick_count", 0)),
		"created_item_runtime_ids": created_item_ids,
		"difficulty": difficulty,
		"draw_count_after": world_state.random_streams.get_draw_count(&"wilderness_challenge"),
		"draw_count_before": draw_before,
		"dropped_item_runtime_ids": dropped_item_ids,
		"input_health": input_health,
		"input_injury_severity": input_injury_severity,
		"output_health": character.vital_state.health,
		"output_injury_severity": character.vital_state.injury_severity,
		"power": power,
		"raw_roll": -1,
		"result_code": String(result_code),
		"risk_taking": risk_taking,
	}
	job.resolution_audit = audit
	_event_specs.append({
		"actor_ids": [character.runtime_id],
		"event_type": &"wilderness_challenge_resolved",
		"payload": audit,
		"priority": 43,
		"result_code": result_code,
		"target_ids": created_item_ids,
	})
	return {"job_succeeded": result_code in [&"challenge_victory", &"challenge_retreated"], "result_code": result_code}


## 构造挑战 NPC：按挑战表 npc_realm_id 从战斗定义读属性 + 境界内置技能。
func _build_challenge_npc(world_state: WorldState, challenge: Dictionary) -> Dictionary:
	if world_state == null or world_state.combat_service == null or world_state.combat_service.get_definitions() == null:
		return {}
	var defs: RefCounted = world_state.combat_service.get_definitions()
	var npc_realm: StringName = StringName(challenge.get("npc_realm_id", "realm_fetal_breath"))
	var attrs: Dictionary = defs.base_attributes(npc_realm)
	var skills: Array[Dictionary] = []
	for skill: Dictionary in defs.realm_skills(npc_realm):
		skills.append({"skill_id": StringName(skill["skill_id"]), "cooldown_remaining": 0})
	return {
		"runtime_id": -1000 - int(challenge.get("difficulty", 0)),
		"name": "挑战守卫·%s" % String(challenge.get("display_name", "试炼")),
		"realm_id": String(npc_realm),
		"max_hp": int(attrs["max_hp"]),
		"current_hp": int(attrs["max_hp"]),
		"attack": int(attrs["attack"]),
		"defense": int(attrs["defense"]),
		"speed": int(attrs["speed"]),
		"max_mana": int(attrs["max_mana"]),
		"current_mana": int(attrs["max_mana"]),
		"mana_regen_per_tick": int(attrs["mana_regen_per_tick"]),
		"skills": skills,
		"is_incapacitated": false,
		"risk_taking": 50,
	}


func _combat_log_retreated(log: Array, character_runtime_id: int) -> bool:
	for entry: Dictionary in log:
		if int(entry.get("actor_id", 0)) == character_runtime_id and String(entry.get("msg", "")).contains("成功撤退"):
			return true
	return false


func _resolve_challenge_issues(decision: Variant) -> void:
	for issue: Variant in decision.issues:
		if issue.issue_type_id == &"issue_wilderness_challenge" and issue.is_active():
			issue.status = &"resolved"
			issue.close_reason_code = &"challenge_attempt_finished"


func _cancel_character_plans_after_death(decision: Variant, resolving_job_runtime_id: int) -> void:
	for other_job: Variant in decision.jobs:
		if other_job.runtime_id != resolving_job_runtime_id and other_job.status in [&"scheduled", &"running"]:
			other_job.status = &"cancelled"
			other_job.result_code = &"owner_died"
	for step: Variant in decision.rolling_plan_steps:
		if step.status in [&"planned", &"ready", &"in_progress", &"blocked"]:
			step.status = &"cancelled"
	for commitment: Variant in decision.commitments:
		if commitment.status == &"active":
			commitment.status = &"released"


func _foreground_job(decision: Variant) -> Variant:
	if decision.foreground_job_runtime_id <= 0:
		return null
	for job: Variant in decision.jobs:
		if job.runtime_id == decision.foreground_job_runtime_id:
			return job
	return null


func _current_ready_step(decision: Variant) -> Variant:
	for step: Variant in decision.rolling_plan_steps:
		if step.status == &"ready":
			return step
	return null


func _is_job_for_current_plan(decision: Variant, job: Variant) -> bool:
	if job.job_type == &"organization_management" or job.source_organization_task_runtime_id > 0:
		return true
	var step: Variant = _find_step(decision, job.source_plan_step_runtime_id)
	return step != null and step.status == &"in_progress" and step.strategy_runtime_id == decision.current_strategy_runtime_id


func _find_step(decision: Variant, runtime_id: int) -> Variant:
	for step: Variant in decision.rolling_plan_steps:
		if step.runtime_id == runtime_id:
			return step
	return null


func _resolve_injury_issues(decision: Variant) -> void:
	for issue: Variant in decision.issues:
		if issue.issue_type_id == &"issue_injury_recovery" and issue.is_active():
			issue.status = &"resolved"
			issue.close_reason_code = &"recovery_completed"


func _job_explanation(decision: Variant) -> Dictionary:
	var job: Variant = _foreground_job(decision)
	if job != null:
		return {
			"foreground_job_runtime_id": job.runtime_id,
			"job_type": String(job.job_type),
			"progress": job.progress,
			"status": String(job.status),
			"workload": job.workload,
		}
	var step: Variant = _current_ready_step(decision)
	if step != null:
		return {"reason_code": "unsupported_step_kind_in_m2_4", "step_kind": String(step.step_kind)}
	return {"reason_code": "no_ready_plan_step"}
