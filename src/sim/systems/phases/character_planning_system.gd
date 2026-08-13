class_name CharacterPlanningSystem
extends RefCounted

const STIMULUS_SCRIPT := preload("res://src/sim/planning/character_issue_stimulus.gd")
const FACTORY_SCRIPT := preload("res://src/sim/planning/character_issue_factory.gd")
const PRIORITY_RESOLVER_SCRIPT := preload("res://src/sim/planning/issue_priority_resolver.gd")
const DEPTH_RESOLVER_SCRIPT := preload("res://src/sim/planning/planning_depth_resolver.gd")
const STRATEGY_PLANNER_SCRIPT := preload("res://src/sim/planning/character_strategy_planner.gd")
const ORGANIZATION_TASK_EXECUTION_SCRIPT := preload("res://src/sim/organizations/organization_task_execution_service.gd")
const SLOT_GAP_EVALUATOR_SCRIPT := preload("res://src/sim/planning/slot_gap_evaluator.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")

# W5（0.3 联动）：研习议题生成条件须与 start_study 创建条件严格一致（含仙稻充足）。
# 与 CultivationProgressionService.STUDY_RICE_COST 同源常量，数值 3 保持一致。
const STUDY_RICE_COST: int = 3

var _calendar_service: CalendarService
var _issue_factory := FACTORY_SCRIPT.new()
var _priority_resolver := PRIORITY_RESOLVER_SCRIPT.new()
var _depth_resolver := DEPTH_RESOLVER_SCRIPT.new()
var _strategy_planner: RefCounted
var _event_specs: Array[Dictionary] = []
var _challenge_template_by_id: Dictionary = {}
var _group_challenge_template: Dictionary = {}
var _organization_tasks: RefCounted
var _goal_category_by_type: Dictionary = {}
var _gap_evaluator: RefCounted
var _stage_books: RefCounted


func _init(calendar_service: CalendarService, catalog: ConfigCatalog) -> void:
	_calendar_service = calendar_service
	_gap_evaluator = SLOT_GAP_EVALUATOR_SCRIPT.new(catalog)
	_stage_books = STAGE_BOOK_SCRIPT.new(catalog)
	_strategy_planner = STRATEGY_PLANNER_SCRIPT.new(catalog)
	_organization_tasks = ORGANIZATION_TASK_EXECUTION_SCRIPT.new(catalog)
	# 掉落池经济（2026-08-08）：挑战模板化——群组挂模板，地点经群组解析。
	for row: Dictionary in catalog.get_csv_rows(&"wilderness_challenges"):
		_challenge_template_by_id[StringName(row["template_id"])] = row
	for row: Dictionary in catalog.get_csv_rows(&"node_groups"):
		var template_id: StringName = StringName(row["challenge_template_id"])
		if template_id != &"" and template_id != &"none":
			_group_challenge_template[StringName(row["group_id"])] = template_id
	for row: Dictionary in catalog.get_csv_rows(&"long_term_goal_types"):
		_goal_category_by_type[StringName(row["goal_type_id"])] = StringName(row["category"])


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
		if character == null or character.life_state != &"alive":
			continue
		# 2026-08-12 留活口机制：昏迷角色不规划/不行动；昏迷到期自动苏醒（重伤恢复）。
		var unco: int = int(character.vital_state.unconscious_until_sim_tick)
		if unco > 0:
			if unco > world_state.absolute_sim_tick:
				continue
			character.vital_state.unconscious_until_sim_tick = 0
			character.vital_state.health = mini(100, int(character.vital_state.health) + 40)
			character.vital_state.injury_severity = maxi(0, int(character.vital_state.injury_severity) - 30)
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
	if character.cultivation_state.immortal_rice_units < character.livelihood_state.target_resource_units:
		result.append(_make_stimulus(
			&"issue_resource_bottleneck", &"resource_bottleneck", &"self_state", character.runtime_id,
			decision.primary_active_goal_runtime_id, &"planned", &"local_repair", 0,
			&"basic_resource_reserve_below_target", {
				"current_units": character.cultivation_state.immortal_rice_units,
				"target_units": character.livelihood_state.target_resource_units,
			}
		))
	var current_location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	var my_rank: int = _realm_rank_of(character)
	# 野外挑战机会：入场即触发（原逻辑）；或修为≥练气者在非挑战点时获得"前往挑战"机会（秘境 move_challenge，#95）。
	# 胜算门槛（2026-08-09 用户拍板）：评估 power vs difficulty，差距过大（打不赢）不生成意愿。
	if (
		not decision.current_strategy_definition_id.is_empty()
		and decision.foreground_job_runtime_id <= 0
		and not _has_active_plan_step(decision.rolling_plan_steps)
	):
		# 角色战力（与挑战结算同口径）：境界 rank×15 + 生命/5 - 伤势/5
		var health: int = int(character.vital_state.health)
		var injury: int = int(character.vital_state.injury_severity)
		var power: int = my_rank * 15 + int(health / 5) - int(injury / 5)
		var challenge_for_issue: Dictionary = {}
		# 当前所在挑战点的模板（若在点上）
		if current_location != null:
			var template_id: StringName = _group_challenge_template.get(StringName(current_location.node_group_id), &"")
			if template_id != &"":
				var at_site: Dictionary = _challenge_template_by_id.get(template_id, {})
				if not at_site.is_empty() and power + 10 >= int(at_site["difficulty"]):
					challenge_for_issue = at_site
		if challenge_for_issue.is_empty() and not _challenge_template_by_id.is_empty():
			# 从所有"打得过"的模板中选最接近自己战力（有挑战性但不送死）的作为机会。
			# 2026-08-09 放宽：不再要求 rank>=2，胎息（rank1）也能尝试 c 级挑战（胜算门槛已保证打得过才去）。
			var best_gap: int = 100000
			for tpl_id: StringName in _challenge_template_by_id.keys():
				var tpl: Dictionary = _challenge_template_by_id[tpl_id]
				if power + 10 < int(tpl["difficulty"]):
					continue  # 打不赢，跳过（送死无意义）
				if _has_finished_challenge(decision.jobs, StringName(tpl["template_id"])):
					continue
				var gap: int = int(tpl["difficulty"]) - power
				if gap < best_gap:
					best_gap = gap
					challenge_for_issue = tpl
		if not challenge_for_issue.is_empty() and not _has_finished_challenge(decision.jobs, StringName(challenge_for_issue["template_id"])):
			result.append(_make_stimulus(
				&"issue_wilderness_challenge", &"known_opportunity", &"location_state", character.runtime_id,
				decision.primary_active_goal_runtime_id, &"planned", &"local_repair", 0,
				&"known_wilderness_challenge_opportunity", {
					"challenge_id": String(challenge_for_issue["template_id"]),
					"difficulty": int(challenge_for_issue["difficulty"]),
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
	_close_stale_plunder_issues(world_state, character, decision)
	_append_plunder_pursuit_stimulus(result, world_state, character, decision)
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
	# ---- A. 新增生活层次刺激源（让六类目标各有牵引）----
	_append_stability_stimulus(result, world_state, character, decision)
	_append_junior_stimulus(result, world_state, character, decision)
	_append_organization_stimulus(result, world_state, character, decision)
	_append_exploration_stimulus(result, world_state, character, decision)
	_append_knowledge_stimulus(result, world_state, character, decision)
	_append_apply_join_stimulus(result, world_state, character, decision)
	# ---- B. 每月自省扫描（§4.5.2 已拍板：gap 驱动为议题主入口，刺激降级为急性 boost）----
	# 路线 B：任一需求槽 gap 超阈值即自动生成对应议题，保证 G3/G4/G6 永不饿死；
	# 路线 A（刺激）只负责 injury/机会/威胁这类需要立刻抢优先级的急性情况。
	_append_introspection_stimuli(result, world_state, character, decision)
	return result


# 每月自省扫描：按 6 槽 gap 生成议题（与评分器共用 SlotGapEvaluator，同一口径）。
# 已由刺激覆盖的槽（G2 急性伤势/寿命、G4 未知世界、G5 组织事务/后辈、G1 修为发展）
# 不重复生成；此处专注"无专属刺激"的贫瘠槽：G3 认知获取、G6 关系网络。
func _append_introspection_stimuli(result: Array, world_state: WorldState, character: Variant, decision: Variant) -> void:
	var gaps: Dictionary = _gap_evaluator.all_gaps(world_state, character)
	# G3 认知获取：信息/情报覆盖不足 → 主动打探（缺口型）
	if float(gaps.get("g3", 0.0)) >= SLOT_GAP_EVALUATOR_SCRIPT.INTROSPECTION_GAP_THRESHOLD:
		result.append(_make_stimulus(
			&"issue_information_gap", &"curiosity", &"self_state", character.runtime_id,
			0, &"free", &"local_repair", 0, &"information_gap_detected",
			{"gap": float(gaps["g3"])}
		))
	# G6 关系网络：关系稀疏/信任低/久未社交 → 社交联结（缺口/周期型，关系专项 P1）
	if float(gaps.get("g6", 0.0)) >= SLOT_GAP_EVALUATOR_SCRIPT.INTROSPECTION_GAP_THRESHOLD:
		result.append(_make_stimulus(
			&"issue_social_bond", &"social_need", &"social_context", character.runtime_id,
			0, &"free", &"local_repair", 0, &"relationship_network_sparse",
			{"gap": float(gaps["g6"])}
		))
	# G6 关系网络：高 sociability 人格周期性想社交（周期/人格型，§4.5.3）
	var sociability: int = int(character.decision_state.personality.get_effective_values().get("sociability", 50))
	if sociability >= 60 and _months_since_last_social(world_state, character) >= 6:
		result.append(_make_stimulus(
			&"issue_social_maintenance", &"social_need", &"social_context", character.runtime_id,
			0, &"free", &"local_repair", 0, &"sociability_wants_contact",
			{"sociability": sociability}
		))
	# 2026-08-12 缺陷#6 找书动机：当前阶段书未掌握满（<4）且脚下/包内无书可研习 → 生成找书议题，
	# 驱动三下游：a 去产出点刷书 / b 去交易买书 / c 抢夺（plunder_pursuit 互补，acquire 管"未知/碰运气"）。
	if _stage_books != null:
		var mastered_count: int = int(_stage_books.progress(character).get("mastered_count", 0))
		if mastered_count < STAGE_BOOK_SCRIPT.QUALIFICATION_COUNT and _stage_books.select_accessible_missing_current_stage_book(world_state, character).is_empty():
			result.append(_make_stimulus(
				&"issue_acquire_technique", &"cultivation", &"self_state", character.runtime_id,
				decision.primary_active_goal_runtime_id, &"free", &"local_repair", 0, &"no_current_stage_book_accessible",
				{"mastered_count": mastered_count}
			))
		# W8（F2-2/F3-1，0.3 联动）：研习议题——有可研习书且 mastered<4 且仙稻足够 → 生成研习议题（planned 级），
		# 与找书议题互补（无书→找书、有书→研习）；生成条件与 start_study 创建条件严格一致（含仙稻）。
		if mastered_count < STAGE_BOOK_SCRIPT.QUALIFICATION_COUNT and not _stage_books.select_accessible_missing_current_stage_book(world_state, character).is_empty():
			if character.cultivation_state.immortal_rice_units >= STUDY_RICE_COST:
				result.append(_make_stimulus(
					&"issue_study_technique", &"cultivation", &"self_state", character.runtime_id,
					decision.primary_active_goal_runtime_id, &"planned", &"local_repair", 0, &"studyable_book_available",
					{"mastered_count": mastered_count}
				))


func _months_since_last_social(world_state: WorldState, character: Variant) -> float:
	var last_social_tick := 0
	for job: Variant in character.decision_state.jobs:
		if job.job_type == &"socialize":
			last_social_tick = maxi(last_social_tick, int(job.created_sim_tick))
	if last_social_tick <= 0:
		return 9999.0
	return float(world_state.absolute_sim_tick - last_social_tick) / float(SLOT_GAP_EVALUATOR_SCRIPT.MINUTES_PER_MONTH)


# 生存稳定：仅寿元剩余偏低触发（原 resource_low 分支已删：
# 仙稻=修炼资源、非生存口粮，资源缺口由 issue_resource_bottleneck(→G1) 承载，§4.4-2 订正）
func _append_stability_stimulus(result: Array, world_state: WorldState, character: Variant, decision: Variant) -> void:
	var goal: Variant = _active_goal_of_category(decision, &"survival")
	if goal == null:
		return
	var lifespan_ratio := 0.0
	if character.cultivation_state.remaining_lifespan_sim_ticks > 0:
		lifespan_ratio = float(character.cultivation_state.remaining_lifespan_sim_ticks) / float(maxi(1, _lifespan_cap(character)))
	if lifespan_ratio < 0.20:
		result.append(_make_stimulus(
			&"issue_stability_risk", &"survival_pressure", &"self_state", character.runtime_id,
			goal.runtime_id, &"free", &"local_repair", 0, &"stability_risk_detected",
			{"lifespan_ratio": lifespan_ratio}
		))


# 培养后辈：身边存在更低境界的可培养对象（后辈∈G5 组织发展，§3.4-3 裁决）
func _append_junior_stimulus(result: Array, world_state: WorldState, character: Variant, decision: Variant) -> void:
	var goal: Variant = _active_goal_of_category(decision, &"organization")
	if goal == null:
		return
	var has_junior := false
	var my_rank: int = _realm_rank_of(character)
	if my_rank <= 0:
		return
	for character_runtime_id: int in world_state.characters.get_runtime_ids():
		if character_runtime_id == character.runtime_id:
			continue
		var other: Variant = world_state.characters.get_character(character_runtime_id)
		if other == null or other.life_state != &"alive":
			continue
		if other.location_runtime_id != character.location_runtime_id:
			continue
		if _realm_rank_of(other) < my_rank:
			has_junior = true
			break
	if has_junior:
		result.append(_make_stimulus(
			&"issue_junior_development", &"mentorship_opportunity", &"social_context", character.runtime_id,
			goal.runtime_id, &"free", &"local_repair", 0, &"junior_candidate_nearby",
			{"has_junior": true}
		))


# 组织事务：所属组织有活跃议题时下沉给成员
func _append_organization_stimulus(result: Array, world_state: WorldState, character: Variant, decision: Variant) -> void:
	var goal: Variant = _active_goal_of_category(decision, &"organization")
	if goal == null or character.organization_runtime_id <= 0:
		return
	var organization: Variant = world_state.organizations.get_organization(character.organization_runtime_id)
	if organization == null:
		return
	var has_issues := false
	for issue: Variant in organization.issues:
		if issue.is_active():
			has_issues = true
			break
	if has_issues:
		result.append(_make_stimulus(
			&"issue_organization_capacity", &"organization_need", &"organization_context", character.runtime_id,
			goal.runtime_id, &"free", &"local_repair", 0, &"organization_has_active_issues",
			{"organization_runtime_id": character.organization_runtime_id}
		))


# 探索未知：认知已知地点少于地图地点一半时触发好奇
func _append_exploration_stimulus(result: Array, world_state: WorldState, character: Variant, decision: Variant) -> void:
	var goal: Variant = _active_goal_of_category(decision, &"exploration")
	if goal == null:
		return
	var known_count: int = decision.cognition.known_location_runtime_ids.size()
	var total_count: int = world_state.map_state.get_location_count()
	if total_count > 0 and known_count < total_count / 2:
		result.append(_make_stimulus(
			&"issue_unknown_world", &"curiosity", &"cognition_state", character.runtime_id,
			goal.runtime_id, &"free", &"local_repair", 0, &"world_largely_unknown",
			{"known_locations": known_count, "total_locations": total_count}
		))


# 1.8 散修自愿入宗：仅对无宗门且认知中已知某活跃宗门（或其驻地的）散修生成求助宗门议题。
# 将已探索到的宗门驻地映射为该散修“已知宗门”，使执行层 _pick_join_target_org / _complete_apply_join 可命中。
func _append_apply_join_stimulus(result: Array, world_state: WorldState, character: Variant, decision: Variant) -> void:
	if int(character.organization_runtime_id) != 0:
		return
	var cognition: Variant = character.decision_state.cognition if (character.decision_state != null and character.decision_state.cognition != null) else null
	if cognition == null:
		return
	var target_org := _find_known_joinable_org(world_state, character, cognition)
	if target_org <= 0:
		return
	if not cognition.known_organization_runtime_ids.has(target_org):
		cognition.known_organization_runtime_ids.append(target_org)
		cognition.version += 1
	result.append(_make_stimulus(
		&"issue_seek_organization", &"social_personal_desire", &"cognition_state", character.runtime_id,
		0, &"planned", &"local_repair", 0, &"known_active_organization_available",
		{"target_organization_runtime_id": target_org}
	))


func _find_known_joinable_org(world_state: WorldState, character: Variant, cognition: Variant) -> int:
	# 已知宗门中挑 active 且有驻地的。
	for oid in cognition.known_organization_runtime_ids:
		var org: Variant = world_state.organizations.get_organization(int(oid))
		if org == null or org.is_dissolved():
			continue
		if int(org.base_location_runtime_id) <= 0:
			continue
		return int(oid)
	# 已知地点中若某处是宗门驻地，则视为已知该宗门（探索即认知）。
	for loc_id in cognition.known_location_runtime_ids:
		for oid in world_state.organizations.get_runtime_ids():
			var org: Variant = world_state.organizations.get_organization(int(oid))
			if org == null or org.is_dissolved():
				continue
			if int(org.base_location_runtime_id) == int(loc_id):
				return int(oid)
	return 0


# 知识缺口：掌握卷章或见闻不足时触发求知
func _append_knowledge_stimulus(result: Array, world_state: WorldState, character: Variant, decision: Variant) -> void:
	var goal: Variant = _active_goal_of_category(decision, &"knowledge")
	if goal == null:
		return
	var mastered_count: int = character.cultivation_state.mastered_chapter_ids.size()
	var known_character_count: int = decision.cognition.known_character_runtime_ids.size()
	if mastered_count < 2 and known_character_count < 5:
		result.append(_make_stimulus(
			&"issue_knowledge_gap", &"curiosity", &"cognition_state", character.runtime_id,
			goal.runtime_id, &"free", &"local_repair", 0, &"knowledge_gap_detected",
			{"mastered_chapters": mastered_count, "known_characters": known_character_count}
		))


# ---- 追猎动机：人物需要突破材料且见闻知悉"某人在某地持有"，形成跨地追猎议题 ----
func _append_plunder_pursuit_stimulus(result: Array, world_state: WorldState, character: Variant, decision: Variant) -> void:
	var needed_definition := _plunder_need_definition(world_state, character)
	if needed_definition.is_empty():
		return
	# 已有活跃追猎议题则不重复生成
	for existing: Variant in decision.issues:
		if existing.issue_type_id == &"issue_plunder_pursuit" and existing.is_active():
			return
	var clue: Dictionary = _find_holder_clue(world_state, character, needed_definition)
	if clue.is_empty():
		return
	result.append(_make_stimulus(
		&"issue_plunder_pursuit", &"resource_acquisition", &"character", int(clue["character_id"]),
		decision.primary_active_goal_runtime_id, &"planned", &"deep_replan", 0, &"known_holder_of_needed_item",
		{
			"holder_character_runtime_id": int(clue["character_id"]),
			"holder_location_runtime_id": int(clue["location_id"]),
			"item_definition_id": String(needed_definition),
		}
	))


# 议题失效处理：已持有目标物或目标死亡 → 追猎议题关闭
func _close_stale_plunder_issues(world_state: WorldState, character: Variant, decision: Variant) -> void:
	for issue: Variant in decision.issues:
		if issue.issue_type_id != &"issue_plunder_pursuit" or not issue.is_active():
			continue
		var definition_id: StringName = StringName(issue.evidence.get("item_definition_id", ""))
		var holder_id := int(issue.subject_runtime_id)
		var holder_location_id := int(issue.evidence.get("holder_location_runtime_id", 0))
		if _owns_definition_local(world_state, character, definition_id):
			issue.status = &"resolved"
			issue.close_reason_code = &"item_obtained"
		elif holder_id > 0:
			var holder: Variant = world_state.characters.get_character(holder_id)
			if holder == null or holder.life_state != &"alive":
				issue.status = &"resolved"
				issue.close_reason_code = &"holder_gone"
			elif character.location_runtime_id == holder_location_id and holder.location_runtime_id != character.location_runtime_id:
				# 已到达目标地点但持有者已离开 → 线索失效
				issue.status = &"resolved"
				issue.close_reason_code = &"holder_left"


func _plunder_need_definition(world_state: WorldState, character: Variant) -> StringName:
	# 沿"抢资源行为链"：扫描已知熟人当前持有、且本角色真正想要（突破材料/道途功法）的物品，
	# 作为抢夺需求的目标物定义。有限认知（仅 known_character_runtime_ids）+ 信任>=30 不劫（道义）。
	for known_id: int in character.decision_state.cognition.known_character_runtime_ids:
		if known_id == character.runtime_id:
			continue
		if _holder_trust(character, known_id) >= 30:
			continue
		var holder: Variant = world_state.characters.get_character(known_id)
		if holder == null or holder.life_state != &"alive":
			continue
		if holder.location_runtime_id == character.location_runtime_id:
			continue
		for item: Variant in world_state.items.get_items_owned_by(known_id):
			if _wants_item(world_state, character, item):
				return item.definition_id
	return &""


func _wants_item(world_state: WorldState, character: Variant, item: Variant) -> bool:
	var iid: StringName = item.definition_id
	if _owns_definition_local(world_state, character, iid):
		return false
	var cult: Variant = character.cultivation_state
	# W3（R3）：前缀匹配覆盖境界专属丹/核（item_breakthrough_pill_<realm> / item_realm_core_<realm>）。
	if String(iid).begins_with("item_breakthrough_pill"):
		return cult.substage_index < 3 and cult.progress_to_next_realm >= 800
	if String(iid).begins_with("item_realm_core"):
		return cult.substage_index == 3 and cult.progress_to_next_realm >= 6000
	if _is_technique_manual(iid):
		# 2026-08-12 附3：口径与 interaction_resolver._wants_item 统一——只认「当前阶段池缺书」，
		# 避免为读不了的错池书生成追猎/抢夺需求。
		if _stage_books != null:
			for ch: StringName in item.content_chapter_ids:
				if _stage_books.is_current_stage_missing(character, ch):
					return true
		else:
			for ch: StringName in item.content_chapter_ids:
				if not cult.mastered_chapter_ids.has(ch):
					return true
	return false


func _is_technique_manual(iid: StringName) -> bool:
	var s := String(iid)
	return s.begins_with("item_book") or s.begins_with("item_manual")


func _owns_definition_local(world_state: WorldState, character: Variant, definition_id: StringName) -> bool:
	for item: Variant in world_state.items.get_items_owned_by(character.runtime_id):
		if item.definition_id == definition_id:
			return true
	return false


# 从见闻中寻找"已知某人物在某地持有目标物"的线索（仅限异地，同地由即时抢夺处理）
func _find_holder_clue(world_state: WorldState, character: Variant, definition_id: StringName) -> Dictionary:
	# 主路径：从见闻（传闻/亲见）中得知某人持有目标物
	for info: RefCounted in character.decision_state.cognition.info_items:
		if info.kind != &"rumor" or int(info.object_runtime_id) <= 0:
			continue
		var item_id := int(info.object_runtime_id)
		var holder_id := int(info.subject_runtime_id)
		if holder_id <= 0 or holder_id == character.runtime_id:
			continue
		info.read_by_decision = true
		var item: Variant = world_state.items.get_item(item_id)
		if item == null or item.definition_id != definition_id:
			continue
		# 2026-08-12 缺陷#1-D：听说的线索可直接追猎，不需先认识对方（传闻即身份信息）。
		var holder: Variant = world_state.characters.get_character(holder_id)
		if holder == null or holder.life_state != &"alive":
			continue
		if holder.location_runtime_id == character.location_runtime_id:
			continue
		return {"character_id": holder_id, "location_id": holder.location_runtime_id}
	# 补充路径（有信息）：已知熟人当前持有目标物且不在同地，即可锁定为追猎目标。
	# 有限认知：仅限 known_character_runtime_ids，不窥探陌生人；信任>=30 的熟人不劫（道义）。
	for known_id: int in character.decision_state.cognition.known_character_runtime_ids:
		if known_id == character.runtime_id:
			continue
		if _holder_trust(character, known_id) >= 30:
			continue
		var holder: Variant = world_state.characters.get_character(known_id)
		if holder == null or holder.life_state != &"alive":
			continue
		if holder.location_runtime_id == character.location_runtime_id:
			continue
		for item: Variant in world_state.items.get_items_owned_by(known_id):
			if item.definition_id == definition_id:
				return {"character_id": known_id, "location_id": holder.location_runtime_id}
	return {}


func _holder_trust(character: Variant, target_runtime_id: int) -> int:
	for relationship: Variant in character.decision_state.relationships:
		if relationship.target_kind == &"character" and relationship.target_runtime_id == target_runtime_id:
			return relationship.trust
	return 0


func _active_goal_of_category(decision: Variant, category: StringName) -> Variant:
	for goal: Variant in decision.long_term_goals:
		if goal.status != &"primary_active" and goal.status != &"secondary_active":
			continue
		var goal_category: StringName = _goal_category_by_type.get(goal.goal_type_definition_id, &"")
		if goal_category == category:
			return goal
	return null


func _lifespan_cap(character: Variant) -> int:
	return 500 * 365 * 1440


func _realm_rank_of(character: Variant) -> int:
	match String(character.realm_definition_id):
		&"realm_fetal_breath": return 1
		&"realm_qi_refining": return 2
		&"realm_foundation": return 3
		&"realm_zifu": return 4
	return 0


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


## 是否还有"在跑得动的"计划步骤。
## blocked 不算：步骤被判 blocked 说明上一次执行失败了，那正是需要重新出题的信号，
## 而不是"我还有计划在跑"。把 blocked 计入活跃会同时压住 issue_no_valid_plan 与派工
## （派工只认 ready），角色就此死锁——实测曾占到整月零作业人月的 100%。
func _has_active_plan_step(steps: Array) -> bool:
	for step: Variant in steps:
		if step.status in [&"planned", &"ready", &"in_progress"]:
			return true
	return false


func _increment_count(counts: Dictionary, key: String) -> void:
	counts[key] = int(counts.get(key, 0)) + 1


func _has_finished_challenge(jobs: Array, challenge_definition_id: StringName) -> bool:
	for job: Variant in jobs:
		if job.challenge_definition_id == challenge_definition_id and job.status in [&"succeeded", &"failed"]:
			return true
	return false
