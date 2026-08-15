class_name JobScheduler
extends RefCounted

const JOB_STATE_SCRIPT := preload("res://src/sim/state/characters/character_job_state.gd")
const TRACE_SCRIPT := preload("res://src/sim/state/world/perceptible_trace_state.gd")
const PERCEPTION_SCRIPT := preload("res://src/sim/cognition/perception_service.gd")
const RELATIONSHIP_STATE_SCRIPT := preload("res://src/sim/state/characters/character_relationship_state.gd")
const ORGANIZATION_DECISION_SERVICE_SCRIPT := preload("res://src/sim/organizations/organization_decision_service.gd")
const ORGANIZATION_TASK_EXECUTION_SCRIPT := preload("res://src/sim/organizations/organization_task_execution_service.gd")
const CULTIVATION_PROGRESSION_SCRIPT := preload("res://src/sim/characters/cultivation_progression_service.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")
const COGNITION_SEEDING := preload("res://src/sim/characters/cognition_seeding_service.gd")
const NODE_DROP_SCRIPT := preload("res://src/sim/economy/node_drop_service.gd")
const LIFESPAN_SCRIPT := preload("res://src/sim/characters/lifespan_service.gd")
const DEATH_SCRIPT := preload("res://src/sim/characters/character_death_service.gd")
const ASSET_TRANSFER_SCRIPT := preload("res://src/sim/economy/asset_transfer_service.gd")
const TERRITORY_WAR_SCRIPT := preload("res://src/sim/organizations/territory_war_service.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")
const RUMOR_FIELD_SCRIPT := preload("res://src/sim/state/world/rumor_field_state.gd")
const LIFESPAN_PILL_CONFIG := preload("res://src/sim/config/lifespan_pill_config.gd")
const MATERIAL_REALM_MAP := preload("res://src/sim/config/material_realm_map.gd")
const MINUTES_PER_STANDARD_DAY: int = 1440
const CULTIVATION_WORKLOAD: int = 30 * MINUTES_PER_STANDARD_DAY
const CULTIVATION_PROGRESS_GAIN: int = 208  # 每次修炼 Job 的修为增量（30天上限，120年锚点反推）
# 2026-08-09 移动口径统一：移动 Job 工作量的唯一权威是 SGS.travel_workload_minutes
# （6 日/亚格、对角 √2）。原宏格口径常量 MOVEMENT_DISTANCE_UNIT /
# MOVEMENT_WORKLOAD_PER_DISTANCE_UNIT 计算出的值在 _build_job 末尾会被无条件覆盖，
# 属死代码，已移除；此处保留兜底工作量供极端路径（目标地点缺失）使用。
const MOVEMENT_FALLBACK_WORKLOAD: int = 6 * MINUTES_PER_STANDARD_DAY
const RESOURCE_WORKLOAD: int = 15 * MINUTES_PER_STANDARD_DAY
const SOCIAL_WORKLOAD: int = 7 * MINUTES_PER_STANDARD_DAY
const INFORMATION_WORKLOAD: int = 10 * MINUTES_PER_STANDARD_DAY
const ROUTINE_WORKLOAD: int = 5 * MINUTES_PER_STANDARD_DAY
const PICKUP_WORKLOAD: int = 1 * MINUTES_PER_STANDARD_DAY

# DEC-002 吞吐修复（余量结转）：一次结算里，同一个人最多再接办几件事。
# 设上限是为了给单月计算量封顶，也避免 0 工作量作业（原地"移动"）把结算卡成死循环。
const MAX_CARRY_OVER_JOBS_PER_SETTLEMENT: int = 3
# 前置位移步骤：这些步骤的"移动"只是去干活的前半程，抵达后应继续执行本体动作，
# 而不是把整个步骤判为完成（否则一次采集/挑战要跨两个月两轮规划）。
const RELOCATION_PRECURSOR_STEP_KINDS: Array[StringName] = [&"move_resource", &"attempt_challenge"]

# P3-B 酒馆（2026-08-10）：每个宏格一座，是"区域消息集散地"。
# 效果分三层：① 打探成功率更高；② 传闻池按本宏格汇聚（别处发生的事在这里也听得到）；
# ③ 温和磁石——只有"想干活却无路可走"的信息兜底才会主动往酒馆走，不改变主线行为分布。
const TAVERN_HEAR_ROLL_THRESHOLD: int = 70      # 酒馆听谣成功率（别处 50）
const TAVERN_INTEL_ROLL_THRESHOLD: int = 30     # 酒馆具体情报命中率（别处 15）
const DEFAULT_HEAR_ROLL_THRESHOLD: int = 50
const DEFAULT_INTEL_ROLL_THRESHOLD: int = 15
const TAVERN_RUMOR_POOL_SIZE: int = 8           # 酒馆可翻阅的传闻条数（别处 4）
const TAVERN_SEEK_MAX_HOPS: int = 2             # 找酒馆最多走 2 跳（酒馆挂在本宏格旅行锚点上）

# 经济闭环（最小运行闭环）：消耗侧 + 采集回补。
# 数值锚点来自 economy_model/config/consumption.csv（标注"待定初值"），须经 1:1:1 行为诊断反复调参。
const RICE_PER_CULTIVATION: int = 60      # 每次修炼消耗的仙稻口粮（consumption.csv: rice_per_cultivation）

var _event_specs: Array[Dictionary] = []
var _cell_location_ids_cache: Dictionary = {}  # cell_runtime_id -> Array[int]（地图 bootstrap 后不变，懒加载）
var _challenge_template_by_id: Dictionary = {}
var _group_challenge_template: Dictionary = {}
var _node_group_by_id: Dictionary = {}
var _chapter_technique_by_id: Dictionary = {}
var _realm_rank: Dictionary = {}
var _realm_by_rank: Dictionary = {}  # rank -> realm_id（2026-08-12 缺陷#6-a 找书境界匹配用）
var _book_realm_by_pool: Dictionary = {}  # pool_id -> [book_realm 境界...]（2026-08-12 缺陷#6-a）
var _node_drop: RefCounted
var _organization_decisions: RefCounted
var _organization_tasks: RefCounted
var _cultivation_progression: RefCounted
var _stage_books: RefCounted
var _lifespan: RefCounted
var _death: RefCounted
var _perception: RefCounted
var _assets: RefCounted
var _territory_war: RefCounted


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
	_assets = ASSET_TRANSFER_SCRIPT.new(catalog)
	_node_drop = NODE_DROP_SCRIPT.new(catalog)
	_territory_war = TERRITORY_WAR_SCRIPT.new()
	# 掉落池经济（2026-08-08）：挑战定义模板化——群组挂模板，地点经群组解析模板。
	for row: Dictionary in catalog.get_csv_rows(&"wilderness_challenges"):
		_challenge_template_by_id[StringName(row["template_id"])] = row
	for row: Dictionary in catalog.get_csv_rows(&"node_groups"):
		_node_group_by_id[StringName(row["group_id"])] = row
		var template_id: StringName = StringName(row["challenge_template_id"])
		if template_id != &"" and template_id != &"none":
			_group_challenge_template[StringName(row["group_id"])] = template_id
	for row: Dictionary in catalog.get_csv_rows(&"realms"):
		_realm_rank[StringName(row["realm_id"])] = int(row["rank"])
		_realm_by_rank[int(row["rank"])] = StringName(row["realm_id"])
	# 2026-08-12 缺陷#6-a 刷书境界匹配：pool → 掉书境界（book_realm payload_ref），
	# 使找书移动只选「掉落境界 = 角色 next_realm」的产出点，避免刷到读不了的错境界书。
	for row: Dictionary in catalog.get_csv_rows(&"node_drop_pools"):
		if String(row.get("payload_kind", "")) != "book_realm":
			continue
		var pool_id: StringName = StringName(row["pool_id"])
		var realms_arr: Array = _book_realm_by_pool.get(pool_id, [])
		realms_arr.append(StringName(row["payload_ref"]))
		_book_realm_by_pool[pool_id] = realms_arr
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


## DEC-002 吞吐修复：月初作业结算入口（由编排器在 start_month 钩子调用，不是一个相位）。
## 只做「推进 → 完成/中断在跑作业 → 余量结转」，绝不新建计划作业——
## 新建仍归 job_scheduling 相位，从而形成「结算 → 规划 → 派工」的单月闭环。
## 生存/寿元结算不在此处重复调用，仍由 job_scheduling 相位统一负责，避免一月两结。
func settle_running_jobs(world_state: WorldState) -> Dictionary:
	_event_specs.clear()
	var errors: Array[String] = []
	var actor_ids: Array[int] = []
	var counts := {"carried_over": 0, "completed": 0, "created": 0, "failed": 0, "interrupted": 0, "progressed": 0}
	for character_runtime_id: int in world_state.characters.get_runtime_ids():
		var character: Variant = world_state.characters.get_character(character_runtime_id)
		if character == null or character.life_state != &"alive":
			continue
		var decision: Variant = character.decision_state
		var job: Variant = _foreground_job(decision)
		if job == null or job.status != &"running":
			continue
		# 富余时长必须在推进之前算：推进会把 last_update 拉到当前 tick，事后就再也看不出剩了多少。
		var surplus_ticks: int = _surplus_ticks(world_state, job)
		var changed := false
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
				if _carry_over_surplus(world_state, character, surplus_ticks, counts, errors) > 0:
					changed = true
			elif not _is_job_for_current_plan(decision, job) and job.interrupt_policy == &"immediate":
				_interrupt_job(decision, job, &"higher_priority_plan_replaced_step")
				counts["interrupted"] += 1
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
			"result_code": &"character_jobs_settled",
		})
	for event_spec: Dictionary in _event_specs:
		var payload: Dictionary = event_spec.get("payload", {})
		if not payload.has("month_index"):
			payload["month_index"] = world_state.flow_state.month_index
		event_spec["payload"] = payload
	return {"errors": errors}


## 提前完成后剩下的富余时长（单位 tick=分钟）：本次可支配时长 - 把当前作业做完实际需要的时长。
func _surplus_ticks(world_state: WorldState, job: Variant) -> int:
	var elapsed: int = world_state.absolute_sim_tick - job.last_update_sim_tick
	if elapsed <= 0:
		return 0
	var speed: int = maxi(1, int(job.effective_speed))
	var remaining_work: int = maxi(0, job.workload - job.progress)
	var needed_ticks: int = int(ceil(float(remaining_work) / float(speed)))
	return maxi(0, elapsed - needed_ticks)


## 余量结转：一件事提前做完，剩下的时间就接着做下一件（"一月多事"）。
## 手法是把富余时长"倒流"给新作业的 last_update，再复用既有推进逻辑——
## 这样移动插值、修炼计时、随机判定全部走同一套账，不另起一套时间口径，确定性不受影响。
func _carry_over_surplus(
	world_state: WorldState, character: Variant, surplus_ticks: int, counts: Dictionary, errors: Array[String]
) -> int:
	var decision: Variant = character.decision_state
	var remaining: int = surplus_ticks
	var carried := 0
	while remaining > 0 and carried < MAX_CARRY_OVER_JOBS_PER_SETTLEMENT:
		if decision.foreground_job_runtime_id > 0 or _has_active_organization_task_commitment(decision):
			break
		if _current_ready_step(decision) == null:
			break
		var create_result: Dictionary = _create_job_for_current_step(world_state, character)
		errors.append_array(create_result.get("errors", []))
		if not bool(create_result.get("created", false)):
			break
		var next_job: Variant = _foreground_job(decision)
		if next_job == null or next_job.status != &"running":
			break
		counts["created"] += 1
		counts["carried_over"] += 1
		carried += 1
		# 信息兜底（无路可走时打听消息）做完一件即终止结转链：打听一次拿到情报就够，
		# 拿富余时间连打 3 次只是"空转刷量"，不是一月多事。真实位移类兜底
		# （moving_to_resource_site / seeking_social_target）不受影响，它们有后续本体动作可续接。
		var informational_fallback: bool = next_job.job_type == &"information" and next_job.is_fallback
		next_job.last_update_sim_tick = world_state.absolute_sim_tick - remaining
		var next_surplus: int = _surplus_ticks(world_state, next_job)
		if _advance_running_job(world_state, character, next_job):
			counts["progressed"] += 1
		if next_job.progress < next_job.workload:
			remaining = 0
			break
		if _complete_job(world_state, character, next_job):
			counts["completed"] += 1
		else:
			counts["failed"] += 1
		remaining = next_surplus
		if informational_fallback:
			remaining = 0
	return carried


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
			var has_pending_plan_step: bool = _has_active_plan_step(decision)
			# 机会型行为优先（仅当无计划步骤待执行时）：脚下有无主之物先顺手取走（战场遗物的回收端，否则掉落物永久沉淀为世界垃圾）。
			var pickup_result: Dictionary = {}
			if not has_pending_plan_step:
				pickup_result = _maybe_create_pickup_job(world_state, character, decision)
				errors.append_array(pickup_result.get("errors", []))
			var perception_result: Dictionary = {}
			if not has_pending_plan_step and not bool(pickup_result.get("created", false)):
				perception_result = _maybe_create_perception_job(world_state, character, decision)
				errors.append_array(perception_result.get("errors", []))
			if bool(pickup_result.get("created", false)) or bool(perception_result.get("created", false)):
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


# 战利品回收端：所在地存在无主之物 -> 拾取（1 天）。
# 缺此环节时，战死者遗物与战场散落物会永久沉淀为无人认领的世界垃圾，物品循环有出无进。
# 确定性：候选按 runtime_id 升序取第一件；取物瞬间登记作业预留，避免同地多人重复立项抢同一件。
func _maybe_create_pickup_job(world_state: WorldState, character: Variant, decision: Variant) -> Dictionary:
	if world_state == null or world_state.items == null or character == null or decision == null:
		return {"created": false, "errors": [] as Array[String]}
	if character.life_state != &"alive" or character.location_runtime_id <= 0:
		return {"created": false, "errors": [] as Array[String]}
	var candidate_ids: Array[int] = []
	for item: Variant in world_state.items.get_items_at_location(character.location_runtime_id):
		if item.claimant_kind != &"unowned":
			continue
		if item.reserved_trade_runtime_id > 0 or item.reserved_job_runtime_id > 0:
			continue
		if item.container_item_runtime_id > 0:
			continue
		candidate_ids.append(int(item.runtime_id))
	if candidate_ids.is_empty():
		return {"created": false, "errors": [] as Array[String]}
	candidate_ids.sort()
	var target_item: Variant = world_state.items.get_item(candidate_ids[0])
	if target_item == null:
		return {"created": false, "errors": [] as Array[String]}
	var job := JOB_STATE_SCRIPT.new()
	job.runtime_id = world_state.allocate_runtime_id()
	job.job_type = &"pickup_item"
	job.source_strategy_runtime_id = 0
	job.source_plan_step_runtime_id = 0
	job.target_item_runtime_id = int(target_item.runtime_id)
	job.status = &"running"
	job.workload = PICKUP_WORKLOAD
	job.created_sim_tick = world_state.absolute_sim_tick
	job.started_sim_tick = world_state.absolute_sim_tick
	job.last_update_sim_tick = world_state.absolute_sim_tick
	job.expected_completion_sim_tick = world_state.absolute_sim_tick + job.workload
	job.interrupt_policy = &"checkpoint"
	job.origin_location_runtime_id = character.location_runtime_id
	job.revision = 1
	target_item.reserved_job_runtime_id = job.runtime_id
	decision.jobs.append(job)
	decision.foreground_job_runtime_id = job.runtime_id
	decision.decision_state_version += 1
	return {"created": true, "errors": [] as Array[String]}


## 拾取结算：保管转移统一走 AssetTransferService；成功后发事件让"谁捡到了什么"进入传播场。
func _complete_pickup_item(world_state: WorldState, character: Variant, job: Variant) -> bool:
	var item: Variant = world_state.items.get_item(job.target_item_runtime_id)
	if item == null:
		return false
	if item.reserved_job_runtime_id == job.runtime_id:
		item.reserved_job_runtime_id = 0
	if item.claimant_kind != &"unowned" or item.location_runtime_id != character.location_runtime_id:
		return false  # 期间被他人先取走或已易主：不伪造结果，交由下一轮重新择物
	if _assets == null:
		return false
	var result: Dictionary = _assets.transfer_custody(world_state, item.runtime_id, &"character", character.runtime_id, &"character", character.runtime_id)
	if not bool(result.get("accepted", false)):
		return false
	if character.decision_state != null and character.decision_state.cognition != null:
		character.decision_state.cognition.add_info_item(
			character.runtime_id, &"intel", character.runtime_id, int(item.runtime_id), &"item_acquired", &"medium", &"identified",
			"拾得无主之物", &"pickup_item", world_state.absolute_sim_tick, world_state.allocate_runtime_id())
	_event_specs.append({
		"actor_ids": [character.runtime_id],
		"event_type": &"character_picked_up_item",
		"payload": {
			"character_runtime_id": character.runtime_id,
			"item_runtime_id": int(item.runtime_id),
			"location_runtime_id": character.location_runtime_id,
		},
		"priority": 45,
		"result_code": &"item_picked_up",
	})
	return true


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
				# 1.8/1.9：抵达类步骤的本体动作（入宗/招人；攻守阵抵达即为参战方，无需额外动作）。
				var arrival_step: Variant = _find_step(decision, job.source_plan_step_runtime_id)
				if arrival_step != null:
					match arrival_step.step_kind:
						&"travel_apply_join":
							_complete_apply_join(world_state, character, arrival_step)
						&"travel_recruit":
							_complete_recruit(world_state, character, job)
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
			# 采集资源点：成功判定通过 → 掉落池 roll + 消耗节点次数；失败 = 被打断（无产出、不扣次数、轻伤）。
			var node_location: Variant = world_state.map_state.get_location(character.location_runtime_id)
			if node_location == null or node_location.remaining_uses <= 0:
				job.result_code = &"gather_resource_depleted"
			elif _roll_gather_success(world_state, character, node_location):
				var drop_result: Dictionary = _node_drop.roll(world_state, node_location, character)
				var drop_rice: int = int(drop_result.get("rice", 0))
				# roll 内部已把仙稻直接计入 immortal_rice_units；此处仅累计权威统计。
				character.livelihood_state.total_resource_units_gathered += drop_rice
				character.livelihood_state.last_result_code = &"node_drop_gathered"
				character.livelihood_state.version += 1
				var group: Dictionary = _node_drop.get_group(node_location)
				_node_drop.consume_use(world_state, node_location, group)
				_resolve_resource_issues(decision)
				job.result_code = &"node_drop_gathered"
			else:
				# 采集被打断：无产出、不消耗次数、受轻伤。
				character.vital_state.health = maxi(1, character.vital_state.health - 10)
				character.vital_state.injury_severity = mini(100, character.vital_state.injury_severity + 15)
				character.vital_state.state_version += 1
				_resolve_resource_issues(decision)
				job.result_code = &"gather_interrupted"
		&"socialize":
			_apply_social_result(world_state, character, job.target_character_runtime_id)
			job.result_code = &"social_interaction_completed"
		&"information":
			# 打听消息：几率获得世界流言/情报（真实信息产出，见 _apply_information_result）
			# 口径对齐 gather_resource：作业执行完毕即 succeeded，"有没有收获"由 result_code 表达。
			# 曾把"没打听到"判成作业失败，导致步骤被误置 blocked、触发无谓重规划（占失败作业 97%）。
			var information_gained: bool = _apply_information_result(world_state, character, job.target_character_runtime_id)
			job.result_code = &"information_action_completed" if information_gained else &"information_nothing_new"
		&"pickup_item":
			succeeded = _complete_pickup_item(world_state, character, job)
			job.result_code = &"item_picked_up" if succeeded else &"item_pickup_unavailable"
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
		&"study_technique", &"write_technique", &"substage_breakthrough", &"realm_breakthrough", &"use_lifespan_pill":
			var growth_result: Dictionary = _cultivation_progression.complete_growth_job(world_state, character, job)
			succeeded = bool(growth_result.get("succeeded", false))
			job.result_code = StringName(growth_result.get("result_code", "growth_job_failed"))
			_event_specs.append_array(growth_result.get("event_specs", []))
	job.status = &"succeeded" if succeeded else &"failed"
	job.revision += 1
	decision.foreground_job_runtime_id = 0
	var step: Variant = _find_step(decision, job.source_plan_step_runtime_id)
	var chained := false
	if step != null:
		chained = _try_chain_relocation_step(world_state, character, step, job, succeeded)
		if chained:
			step.status = &"ready"
		else:
			step.status = &"ready" if job.is_fallback and succeeded else (&"completed" if succeeded else &"blocked")
		step.revision += 1
	for commitment: Variant in decision.commitments:
		if commitment.status == &"active" and commitment.plan_step_runtime_id == job.source_plan_step_runtime_id:
			# 链式续做时目标还没达成，承诺不能提前结清，否则下一段动作会失去时间预算。
			if not job.is_fallback and not chained:
				commitment.status = &"fulfilled" if succeeded else &"released"
			commitment.revision += 1
	return succeeded


## DEC-002 吞吐修复（前置位移链）：抵达目的地不等于步骤完成。
## "去资源点采集""去秘境挑战"本来就是位移 + 本体动作两段；
## 原先移动一完成整个步骤就判 completed，本体动作要等下个月重新规划才排得上，
## 白白多烧一个月。这里在抵达且现场确实可作业时把步骤放回 ready，
## 由余量结转在同一次结算里接着把本体动作做掉。
## 返回 true = 步骤已续接，调用方须保持 ready 且不结清承诺。
func _try_chain_relocation_step(
	world_state: WorldState, character: Variant, step: Variant, job: Variant, succeeded: bool
) -> bool:
	if not succeeded or job.job_type != &"move" or job.is_fallback:
		return false
	if job.source_organization_task_runtime_id > 0:
		return false
	if not RELOCATION_PRECURSOR_STEP_KINDS.has(step.step_kind):
		return false
	var location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	if location == null or location.remaining_uses <= 0:
		return false
	# 关键：绝不原地改写 step.step_kind。滚动规划器 _get_or_create_step 按 step_kind
	# 认领步骤的 identity，一旦改写，次月规划器找不到原 kind → 整表 cancel + 新建，
	# 而新建的 move_resource 在"人已站在矿上"时选点返回空 → 掉进 information 兜底空转。
	# 正确做法：保持 step 原 kind + ready，由余量结转再次派工；派工侧已能识别
	# "站在资源点/挑战点上"就地开工（见 _create_job_for_current_step 的就地采集分支）。
	match step.step_kind:
		&"attempt_challenge":
			return not _challenge_template_for_location(location).is_empty()
		&"move_resource":
			return location.location_type == &"resource_site"
	return false


# ============================================================
# 1.8 招人/入宗自愿化（抵达类步骤本体动作）
# 全部由单位自我意愿驱动：散修主动赴宗门驻地入宗、成员主动游说已知散修入宗。
# 绝无系统硬指派——系统只提供"移动 + 抵达后登记"的通道，去留由角色自身决定。
# ============================================================
func _organization_base_location(world_state: WorldState, org_id: int) -> int:
	if org_id <= 0:
		return 0
	var org: Variant = world_state.organizations.get_organization(org_id)
	if org == null:
		return 0
	return int(org.base_location_runtime_id)


func _pick_join_target_org(world_state: WorldState, character: Variant) -> int:
	var cognition: Variant = character.decision_state.cognition if (character.decision_state != null and character.decision_state.cognition != null) else null
	if cognition == null:
		return 0
	var known: Array = cognition.known_organization_runtime_ids
	if known.is_empty():
		return 0
	# 在已知宗门里挑一个 active 且有驻地的（自愿选择，命中第一个即可）。
	for oid in known:
		var org: Variant = world_state.organizations.get_organization(int(oid))
		if org == null or org.is_dissolved():
			continue
		if int(org.base_location_runtime_id) <= 0:
			continue
		return int(oid)
	return 0


func _org_at_location(world_state: WorldState, location_runtime_id: int) -> int:
	if location_runtime_id <= 0:
		return 0
	for oid in world_state.organizations.get_runtime_ids():
		var org: Variant = world_state.organizations.get_organization(int(oid))
		if org != null and int(org.base_location_runtime_id) == location_runtime_id:
			return int(oid)
	return 0


func _complete_apply_join(world_state: WorldState, character: Variant, step: Variant) -> void:
	if int(character.organization_runtime_id) != 0:
		return
	var target_org: int = _org_at_location(world_state, character.location_runtime_id)
	if target_org <= 0:
		return
	var org: Variant = world_state.organizations.get_organization(target_org)
	if org == null or org.is_dissolved():
		return
	character.organization_runtime_id = target_org
	if target_org not in org.member_character_runtime_ids:
		org.member_character_runtime_ids.append(character.runtime_id)
	var cognition: Variant = character.decision_state.cognition if (character.decision_state != null and character.decision_state.cognition != null) else null
	if cognition != null:
		cognition.add_known_organization(target_org)
		cognition.version += 1
	_event_specs.append({
		"actor_ids": [character.runtime_id],
		"event_type": &"character_joined_organization",
		"payload": {
			"character_runtime_id": character.runtime_id,
			"organization_runtime_id": target_org,
			"location_runtime_id": character.location_runtime_id,
			"month_index": world_state.flow_state.month_index,
		},
		"priority": 30,
		"result_code": "voluntary_join_accepted",
		"target_ids": [target_org, character.runtime_id],
	})


func _pick_recruit_target(world_state: WorldState, character: Variant) -> int:
	var cognition: Variant = character.decision_state.cognition if (character.decision_state != null and character.decision_state.cognition != null) else null
	if cognition == null:
		return 0
	for cid in cognition.known_character_runtime_ids:
		var c: Variant = world_state.characters.get_character(int(cid))
		if c == null or c.life_state != &"alive":
			continue
		if int(c.organization_runtime_id) != 0:
			continue
		return int(cid)
	return 0


func _complete_recruit(world_state: WorldState, character: Variant, job: Variant) -> void:
	var recruit_id: int = int(job.target_character_runtime_id)
	if recruit_id <= 0:
		return
	var tchar: Variant = world_state.characters.get_character(recruit_id)
	if tchar == null or tchar.life_state != &"alive" or int(tchar.organization_runtime_id) != 0:
		return
	var my_org: int = int(character.organization_runtime_id)
	if my_org <= 0:
		return
	var org: Variant = world_state.organizations.get_organization(my_org)
	if org == null or org.is_dissolved():
		return
	tchar.organization_runtime_id = my_org
	if my_org not in org.member_character_runtime_ids:
		org.member_character_runtime_ids.append(recruit_id)
	var tcog: Variant = tchar.decision_state.cognition if (tchar.decision_state != null and tchar.decision_state.cognition != null) else null
	if tcog != null:
		tcog.add_known_organization(my_org)
		tcog.version += 1
	_event_specs.append({
		"actor_ids": [character.runtime_id],
		"event_type": &"character_recruited_to_organization",
		"payload": {
			"recruiter_runtime_id": character.runtime_id,
			"character_runtime_id": recruit_id,
			"organization_runtime_id": my_org,
			"location_runtime_id": tchar.location_runtime_id,
			"month_index": world_state.flow_state.month_index,
		},
		"priority": 30,
		"result_code": "voluntary_recruit_accepted",
		"target_ids": [my_org, recruit_id],
	})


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
			workload = MOVEMENT_FALLBACK_WORKLOAD
		&"move_resource":
			# 人已经站在可用资源点上时，_select_resource_movement 按设计返回空（无处可去）。
			# 原先这会掉进"打听消息"兜底——站在矿上却去唠嗑，把世界产出点的供给白白吃掉。
			# 位移只是手段，目的是采集：现场可采就地开采，这才是这一步的本意。
			var standing_site: Variant = world_state.map_state.get_location(character.location_runtime_id)
			if standing_site != null and standing_site.location_type == &"resource_site" and standing_site.remaining_uses > 0:
				job_type = &"gather_resource"
				workload = RESOURCE_WORKLOAD
			else:
				var resource_movement: Dictionary = _select_resource_movement(world_state, character)
				if resource_movement.is_empty():
					# 无已知资源路径：改为打听消息（真实信息产出），而非空转。
					# P3-B：本宏格有已知酒馆就先过去打听——酒馆命中率更高、传闻按宏格汇聚，
					# 顺带把人聚到一起（窥探/结怨/抢夺的前置条件）。
					var tavern_move: Dictionary = _select_tavern_movement(world_state, character)
					if tavern_move.is_empty():
						job_type = &"information"
						workload = INFORMATION_WORKLOAD
						is_fallback = true
						fallback_reason_code = &"no_known_resource_path"
					else:
						job_type = &"move"
						target_location_runtime_id = int(tavern_move["target_location_runtime_id"])
						route_runtime_id = int(tavern_move["route_runtime_id"])
						workload = MOVEMENT_FALLBACK_WORKLOAD
						is_fallback = true
						fallback_reason_code = &"seeking_tavern_for_information"
				else:
					job_type = &"move"
					target_location_runtime_id = int(resource_movement["target_location_runtime_id"])
					route_runtime_id = int(resource_movement["route_runtime_id"])
					workload = MOVEMENT_FALLBACK_WORKLOAD
		&"recover":
			job_type = &"recover"
			workload = maxi(MINUTES_PER_STANDARD_DAY, character.vital_state.injury_severity * MINUTES_PER_STANDARD_DAY)
		&"gather_resource":
			var current_location: Variant = world_state.map_state.get_location(character.location_runtime_id)
			if current_location != null and current_location.location_type == &"resource_site" and current_location.remaining_uses > 0:
				job_type = &"gather_resource"
				workload = RESOURCE_WORKLOAD
			else:
				# 采集步骤天生带位移前置：不在资源点就先走过去，这才是这一步的本意。
				# 原先直接掉"打听消息"兜底 —— 想采矿却站着唠嗑，占全部作业的 47.4%，
				# 是吃掉世界产出点供给（DEC-002 主线）的最大空转源。
				var to_site: Dictionary = _select_resource_movement(world_state, character)
				if to_site.is_empty():
					# 认知里确实没有任何可用资源点（或无已知路径）：打听消息换情报是合理的下一手。
					# P3-B：优先去本宏格酒馆打听（命中率更高 + 传闻汇聚 + 人烟聚集）。
					var tavern_move: Dictionary = _select_tavern_movement(world_state, character)
					if tavern_move.is_empty():
						job_type = &"information"
						workload = INFORMATION_WORKLOAD
						is_fallback = true
						fallback_reason_code = &"no_known_resource_path"
					else:
						job_type = &"move"
						target_location_runtime_id = int(tavern_move["target_location_runtime_id"])
						route_runtime_id = int(tavern_move["route_runtime_id"])
						workload = MOVEMENT_FALLBACK_WORKLOAD
						is_fallback = true
						fallback_reason_code = &"seeking_tavern_for_information"
				else:
					# 位移段标记为 fallback：步骤本体（采集）尚未完成，
					# _complete_job 会把步骤保持 ready，由余量结转在同月接着开采。
					job_type = &"move"
					target_location_runtime_id = int(to_site["target_location_runtime_id"])
					route_runtime_id = int(to_site["route_runtime_id"])
					workload = MOVEMENT_FALLBACK_WORKLOAD
					is_fallback = true
					fallback_reason_code = &"moving_to_resource_site"
		&"mentor", &"socialize":
			# mentor（育后辈，G5 传承型）与 socialize（G6 关系网络）行为层一致：
			# 先找同地熟人社交；无人则按策略模式择地移动（deepen_bond 优先已知关系地点）。
			# （Pkg-3：G6 三候选 seek_companionship/deepen_bond/mutual_assist 全复用此分支）
			var prefer_known: bool = _social_mode_for_step(decision, step) == &"strategy_deepen_bond"
			target_character_runtime_id = _select_colocated_character(character, world_state)
			if target_character_runtime_id <= 0:
				# 没有社交对象：主动移动去寻找他处人物，而非原地空转
				var social_movement: Dictionary = _select_social_movement(world_state, character, prefer_known)
				if not social_movement.is_empty():
					job_type = &"move"
					target_location_runtime_id = int(social_movement["target_location_runtime_id"])
					route_runtime_id = int(social_movement["route_runtime_id"])
					workload = MOVEMENT_FALLBACK_WORKLOAD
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
		&"inquire":
			# 主动打探情报（G3 缺口型，Pkg-1）：复用既有打听 job，产出 rumor+intel，零新逻辑。
			job_type = &"information"
			workload = INFORMATION_WORKLOAD
			target_character_runtime_id = _select_colocated_character(character, world_state)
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
			var challenge: Dictionary = {} if location == null else _challenge_template_for_location(location)
			if challenge.is_empty():
				# 秘境 move_challenge（#95/#96）：不在挑战点 → 移动至挑战点。
				# 段位匹配优先（2026-08-09 用户拍板）：先找与自身段位匹配的挑战点（有胜算），
				# 找不到再放宽到最近可达点——避免低段位角色去送死、也避免 b/a 级挑战点长期空置。
				var my_rank: int = int(_realm_rank.get(character.realm_definition_id, 1))
				var best: Dictionary = {}
				var best_cost: int = -1
				var second: Dictionary = {}
				var second_cost: int = -1
				var fallback: Dictionary = {}
				var fallback_cost: int = -1
				for loc_id: int in world_state.map_state.get_all_location_runtime_ids():
					var cloc: Variant = world_state.map_state.get_location(loc_id)
					if cloc == null or cloc.remaining_uses <= 0:
						continue
					var tpl: Dictionary = _challenge_template_for_location(cloc)
					if tpl.is_empty():
						continue
					var path := SGS.find_path_cached(Vector2i(character.subgrid_x, character.subgrid_y), Vector2i(cloc.subgrid_x, cloc.subgrid_y))
					if path.is_empty():
						continue
					var cost: int = SGS.travel_workload_minutes(Vector2i(character.subgrid_x, character.subgrid_y), Vector2i(cloc.subgrid_x, cloc.subgrid_y))
					# 挑战点难度档（tier 由模板 difficulty 推断）：<45=c(胎息级)、45-59=b(练气级)、>=60=a(筑基级)
					var tpl_difficulty: int = int(tpl.get("difficulty", 0))
					var tpl_rank := 2
					if tpl_difficulty >= 60:
						tpl_rank = 3
					elif tpl_difficulty < 45:
						tpl_rank = 1
					var rank_gap: int = absi(my_rank - tpl_rank)
					if rank_gap == 0:
						if best_cost < 0 or cost < best_cost:
							best_cost = cost
							best = {"target_location_runtime_id": cloc.runtime_id}
					elif rank_gap == 1:
						if second_cost < 0 or cost < second_cost:
							second_cost = cost
							second = {"target_location_runtime_id": cloc.runtime_id}
					if fallback_cost < 0 or cost < fallback_cost:
						fallback_cost = cost
						fallback = {"target_location_runtime_id": cloc.runtime_id}
				var chosen: Dictionary = best if not best.is_empty() else (second if not second.is_empty() else fallback)
				if chosen.is_empty():
					job_type = &"information"
					workload = INFORMATION_WORKLOAD
					is_fallback = true
					fallback_reason_code = &"challenge_no_longer_available"
				else:
					job_type = &"move"
					target_location_runtime_id = int(chosen["target_location_runtime_id"])
					workload = maxi(1, best_cost if not best.is_empty() else (second_cost if not second.is_empty() else fallback_cost))
			else:
				job_type = &"wilderness_challenge"
				workload = int(challenge["workload_days"]) * MINUTES_PER_STANDARD_DAY
		&"substage_breakthrough":
			var pill_id := _find_owned_item_id(world_state, character, MATERIAL_REALM_MAP.pill_for_realm(character.realm_definition_id))
			if pill_id <= 0:
				return {"created": false, "errors": []}
			var substage_result: Dictionary = _cultivation_progression.start_substage_breakthrough(world_state, character.runtime_id, pill_id)
			if bool(substage_result.get("accepted", false)):
				_link_started_job(character, step)
				return {"created": true, "errors": [], "job_runtime_id": int(substage_result.get("job_runtime_id", 0))}
			return {"created": false, "errors": []}
		&"realm_breakthrough":
			var core_id := _find_owned_item_id(world_state, character, MATERIAL_REALM_MAP.core_for_next_realm(MATERIAL_REALM_MAP.next_realm_of(character.realm_definition_id)))
			if core_id <= 0:
				return {"created": false, "errors": []}
			var realm_result: Dictionary = _cultivation_progression.start_realm_breakthrough(world_state, character.runtime_id, core_id)
			if bool(realm_result.get("accepted", false)):
				_link_started_job(character, step)
				return {"created": true, "errors": [], "job_runtime_id": int(realm_result.get("job_runtime_id", 0))}
			return {"created": false, "errors": []}
		&"use_lifespan_pill":
			# 优先服用高价值丹（仙>玄>灵>凡）；任一可服用即开工，否则本月不排此步。
			# CD/上限/控制权已在 start_use_lifespan_pill 内复核，拒绝则自然回落。
			for pill_def: StringName in LIFESPAN_PILL_CONFIG.PILL_TIER_ORDER:
				var pid := _find_owned_item_id(world_state, character, pill_def)
				if pid <= 0:
					continue
				var pill_result: Dictionary = _cultivation_progression.start_use_lifespan_pill(world_state, character.runtime_id, pid)
				if bool(pill_result.get("accepted", false)):
					_link_started_job(character, step)
					return {"created": true, "errors": [], "job_runtime_id": int(pill_result.get("job_runtime_id", 0))}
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
		&"write_technique":
			var write_target: Dictionary = _select_write_target(world_state, character)
			if write_target.is_empty():
				return {"created": false, "errors": []}
			var chapter_ids: Array[StringName] = write_target["chapter_ids"]
			var write_result: Dictionary = _cultivation_progression.start_writing(
				world_state, character.runtime_id, chapter_ids
			)
			if bool(write_result.get("accepted", false)):
				_link_started_job(character, step)
				return {"created": true, "errors": [], "job_runtime_id": int(write_result.get("job_runtime_id", 0))}
			return {"created": false, "errors": []}
		&"move_base":
			var base_movement: Dictionary = _select_base_movement(world_state, character)
			if base_movement.is_empty():
				return {"created": false, "errors": []}
			job_type = &"move"
			target_location_runtime_id = int(base_movement["target_location_runtime_id"])
			route_runtime_id = int(base_movement["route_runtime_id"])
			workload = MOVEMENT_FALLBACK_WORKLOAD
		&"move_hunt":
			var hunt_movement: Dictionary = _select_hunt_movement(world_state, character)
			if hunt_movement.is_empty():
				return {"created": false, "errors": []}
			job_type = &"move"
			target_location_runtime_id = int(hunt_movement["target_location_runtime_id"])
			route_runtime_id = int(hunt_movement["route_runtime_id"])
			workload = MOVEMENT_FALLBACK_WORKLOAD
		&"travel_apply_join":
			# 1.8 散修自愿赴宗门驻地申请入宗：先移动至目标宗门基地；抵达后由 _complete_job 执行入宗。
			# 目标宗门由角色认知中已知宗门里挑（自愿选择），无已知宗门则本月不排此步。
			if int(character.organization_runtime_id) != 0:
				return {"created": false, "errors": []}
			var join_org: int = _pick_join_target_org(world_state, character)
			if join_org <= 0:
				return {"created": false, "errors": []}
			var join_base: int = _organization_base_location(world_state, join_org)
			if join_base <= 0:
				return {"created": false, "errors": []}
			job_type = &"move"
			target_location_runtime_id = join_base
			workload = MOVEMENT_FALLBACK_WORKLOAD
		&"travel_recruit":
			# 1.8 宗门成员游说散修入我宗：先移动至目标散修所在地；抵达后由 _complete_job 执行说服入宗。
			# 目标散修由角色认知中已知的散修里挑（自愿游说），无则本月不排此步。
			if int(character.organization_runtime_id) <= 0:
				return {"created": false, "errors": []}
			var recruit_target: int = _pick_recruit_target(world_state, character)
			if recruit_target <= 0:
				return {"created": false, "errors": []}
			var tchar: Variant = world_state.characters.get_character(recruit_target)
			if tchar == null or int(tchar.organization_runtime_id) != 0:
				return {"created": false, "errors": []}
			job_type = &"move"
			target_location_runtime_id = int(tchar.location_runtime_id)
			target_character_runtime_id = recruit_target
			workload = MOVEMENT_FALLBACK_WORKLOAD
		&"travel_attack_array":
			# 1.9 攻方成员自愿前往敌占领地大阵助战：移动至 war 记录的大阵地点；抵达即作为攻方参战方。
			# 仅当己方作为攻方有进行中的战争时才排（无战则本月不排）。
			var atk_war: Variant = _territory_war.active_war_for_attacker(world_state, int(character.organization_runtime_id))
			if atk_war == null or int(character.organization_runtime_id) <= 0:
				return {"created": false, "errors": []}
			var atk_loc: int = int(atk_war.get("array_location_runtime_id", 0))
			if atk_loc <= 0:
				return {"created": false, "errors": []}
			job_type = &"move"
			target_location_runtime_id = atk_loc
			workload = MOVEMENT_FALLBACK_WORKLOAD
		&"travel_defend_array":
			# 1.9 守方成员自愿前往己方领地大阵守阵：移动至 war 记录的大阵地点；抵达即作为守方参战方。
			var def_war: Variant = _territory_war.active_war_for_defender(world_state, int(character.organization_runtime_id))
			if def_war == null or int(character.organization_runtime_id) <= 0:
				return {"created": false, "errors": []}
			var def_loc: int = int(def_war.get("array_location_runtime_id", 0))
			if def_loc <= 0:
				return {"created": false, "errors": []}
			job_type = &"move"
			target_location_runtime_id = def_loc
			workload = MOVEMENT_FALLBACK_WORKLOAD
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
		var cloc: Variant = world_state.map_state.get_location(character.location_runtime_id)
		var challenge: Dictionary = _challenge_template_for_location(cloc)
		job.challenge_definition_id = StringName(challenge.get("template_id", ""))
	decision.jobs.append(job)
	decision.foreground_job_runtime_id = job.runtime_id
	step.status = &"in_progress"
	step.revision += 1
	decision.decision_state_version += 1
	return {"created": true, "errors": [], "job": job}


func _select_movement_target(world_state: WorldState, character: Variant) -> Dictionary:
	# 2026-08-12 缺陷#6-a/b 联通：找书议题活跃时，移动目标优先「书产出点」（resource/challenge 均挂
	# book_realm 掉落），无产出点可去则回落酒馆（b 交易场景）——仅改变目标选择，不碰评分权重。
	var book_movement: Dictionary = _select_book_production_movement(world_state, character)
	if not book_movement.is_empty():
		return book_movement
	var location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	if location == null:
		return {}
	var route_ids: Array[int] = location.route_runtime_ids.duplicate()
	route_ids.sort()
	var here := Vector2i(int(character.subgrid_x), int(character.subgrid_y))
	# 2026-08-13 E锚·尺② C（探索性移动放宽）：探索不再限"已知地点/已知路线"——
	# 当前位置可见路线通往的未访问地点（未知但可达）均可作为探索目标；内容型地点
	# （资源/挑战/酒馆/遗迹）优先于一般地点；到访时由 _learn_arrival_surroundings 扩展认知。
	var visited_locations: Dictionary = {character.location_runtime_id: true}
	var previous_location_runtime_id := 0
	for previous_job: Variant in character.decision_state.jobs:
		if previous_job.job_type != &"move" or previous_job.status != &"succeeded":
			continue
		visited_locations[previous_job.origin_location_runtime_id] = true
		visited_locations[previous_job.target_location_runtime_id] = true
		previous_location_runtime_id = previous_job.origin_location_runtime_id
	var candidates: Array[Dictionary] = []
	for route_runtime_id: int in route_ids:
		var route: Variant = world_state.map_state.get_route(route_runtime_id)
		if route == null:
			continue
		var target_id: int = route.to_location_runtime_id if route.from_location_runtime_id == character.location_runtime_id else route.from_location_runtime_id
		var target_loc: Variant = world_state.map_state.get_location(target_id)
		var cost: int = 0 if target_loc == null else SGS.travel_workload_minutes(
			here, Vector2i(int(target_loc.subgrid_x), int(target_loc.subgrid_y))
		)
		candidates.append({
			"content_rank": _explore_content_rank(target_loc),
			"distance": route.distance,
			"route_runtime_id": route.runtime_id,
			"target_location_runtime_id": target_id,
			"travel_cost": cost,
		})
	if candidates.is_empty():
		return {}
	# 排序：内容型优先（rank 降序）→ 权威亚格耗时升序（近的优先）→ 目标 id 兜底保证确定性。
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ar := int(a["content_rank"])
		var br := int(b["content_rank"])
		if ar != br:
			return ar > br
		if int(a["travel_cost"]) != int(b["travel_cost"]):
			return int(a["travel_cost"]) < int(b["travel_cost"])
		return int(a["target_location_runtime_id"]) < int(b["target_location_runtime_id"])
	)
	for candidate: Dictionary in candidates:
		if not visited_locations.has(int(candidate["target_location_runtime_id"])):
			return candidate
	for candidate: Dictionary in candidates:
		if int(candidate["target_location_runtime_id"]) != previous_location_runtime_id:
			return candidate
	return candidates[0]


# 探索目标内容优先级：资源/挑战/酒馆/遗迹为内容型（探索=发现资源/挑战/社交场），
# 宗门基地次之，纯导航锚点最低——保证探索"有意义地发现"，而非空转走锚点网。
func _explore_content_rank(target_loc: Variant) -> int:
	if target_loc == null:
		return 0
	var t: StringName = target_loc.location_type
	if t in [&"resource_site", &"challenge_site", &"tavern", &"ruin"]:
		return 2
	if t == &"organization_base":
		return 1
	return 0


## 到访学习：习得所在地点周边 CognitionSeedingService.DEFAULT_RADIUS 跳以内的见闻。
## 2026-08-09（DEC-002 批D′-1）：半径由 1 提到 2，并抽出到共享服务，与新人入世口径统一。
## 原因见 CognitionSeedingService 头注释——星形挂载拓扑下 1 跳学不到挂在邻锚点上的产出节点。
func _learn_arrival_surroundings(world_state: WorldState, character: Variant) -> void:
	var location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	if location == null:
		return
	if COGNITION_SEEDING.seed_surroundings(world_state, character, location):
		character.decision_state.cognition.version += 1


## 采集成功判定（掉落池经济 §9.3）：境界 rank vs 节点 tier 难度。
## rank < tier → 低成功率（胎息闯 A 级基本白跑）；rank ≥ tier+1 → 高成功率。
## 2026-08-09 上调（DEC-002 批B）：0.85/0.65/0.25 → 0.90/0.75/0.40。
## 动机：实测采集 224 次中断 87 次（成功率 60.7%），叠加认知/抵达两道闸后年成功执行仅 17.7 次；
## 越阶采集 0.25 过苛，使"跨级搏一把"永远是负期望，压制了远端高阶点的利用。
func _roll_gather_success(world_state: WorldState, character: Variant, location: Variant) -> bool:
	var rank: int = int(_realm_rank.get(character.realm_definition_id, 1))
	var tier: int = _node_tier_value(location)
	var success_chance: float = 0.90 if rank > tier else (0.75 if rank == tier else 0.40)
	var roll_value: float = float(world_state.random_streams.next_u32(&"node_drop") % 1000) / 1000.0
	return roll_value < success_chance


func _node_tier_value(location: Variant) -> int:
	var group: Dictionary = _node_group_by_id.get(StringName(location.node_group_id), {})
	match String(group.get("tier", "")):
		"c":
			return 1
		"b":
			return 2
		"a":
			return 3
	return 1


## 按地点解析挑战模板：地点 → 群组 → 模板（掉落池经济模板化）。
func _challenge_template_for_location(location: Variant) -> Dictionary:
	if location == null or location.node_group_id == &"":
		return {}
	var template_id: StringName = _group_challenge_template.get(StringName(location.node_group_id), &"")
	if template_id == &"":
		return {}
	return _challenge_template_by_id.get(template_id, {})


# 2026-08-12 缺陷#6-a/b 联通：找书议题活跃时，移动目标优先「书产出点」（resource/challenge 均挂
# book_realm 掉落），无产出点可去则回落酒馆（b 交易场景）——仅改变目标选择，不碰评分权重。
func _has_active_acquire_issue(character: Variant) -> bool:
	for issue: Variant in character.decision_state.issues:
		if issue.issue_type_id == &"issue_acquire_technique" and issue.is_active():
			return true
	return false


func _select_book_production_movement(world_state: WorldState, character: Variant) -> Dictionary:
	if not _has_active_acquire_issue(character):
		return {}
	var cognition: Variant = character.decision_state.cognition
	# 2026-08-12 缺陷#6-a 境界匹配：只去「掉落境界 = 角色 next_realm」的产出点（tier a→zifu/b→foundation/c→qi_refining），
	# 避免刷到读不了的错境界书（此前 65 次挑战刷书却几乎无研习的根因）。
	var current_rank: int = int(_realm_rank.get(character.realm_definition_id, 0))
	var next_realm: StringName = _realm_by_rank.get(current_rank + 1, &"")
	var targets: Dictionary = {}
	for location_runtime_id: int in cognition.known_location_runtime_ids:
		var location: Variant = world_state.map_state.get_location(location_runtime_id)
		if location == null or location.remaining_uses <= 0:
			continue
		if location.location_type != &"resource_site" and location.location_type != &"challenge_site":
			continue
		if next_realm != &"":
			var group: Dictionary = _node_group_by_id.get(StringName(location.node_group_id), {})
			var pool_books: Array = _book_realm_by_pool.get(StringName(group.get("pool_id", "")), [])
			if not pool_books.has(next_realm):
				continue  # 该产出点不掉我需要的境界书
		targets[location_runtime_id] = true
	if targets.is_empty():
		return _select_tavern_movement(world_state, character)  # b 次选：去酒馆找交易机会
	if targets.has(character.location_runtime_id):
		return {}
	var here := Vector2i(int(character.subgrid_x), int(character.subgrid_y))
	var best: Dictionary = {}
	var best_cost: int = -1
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
			if targets.has(neighbor):
				var target_loc: Variant = world_state.map_state.get_location(neighbor)
				if target_loc != null:
					var cost: int = SGS.travel_workload_minutes(
						here, Vector2i(int(target_loc.subgrid_x), int(target_loc.subgrid_y))
					)
					if best_cost < 0 or cost < best_cost or (cost == best_cost and neighbor < int(best.get("resource_location_runtime_id", 0))):
						var first: Variant = world_state.map_state.get_route(first_route)
						var next_location: int = first.to_location_runtime_id if first.from_location_runtime_id == character.location_runtime_id else first.from_location_runtime_id
						best_cost = cost
						best = {
							"distance": first.distance,
							"route_runtime_id": first.runtime_id,
							"target_location_runtime_id": next_location,
							"resource_location_runtime_id": neighbor,
						}
			pending.append({"first_route": first_route, "location": neighbor})
	return best


func _select_resource_movement(world_state: WorldState, character: Variant) -> Dictionary:
	var cognition: Variant = character.decision_state.cognition
	var resource_targets: Dictionary = {}
	for location_runtime_id: int in cognition.known_location_runtime_ids:
		var location: Variant = world_state.map_state.get_location(location_runtime_id)
		if location != null and location.location_type == &"resource_site" and location.remaining_uses > 0:
			resource_targets[location_runtime_id] = true
	if resource_targets.has(character.location_runtime_id):
		return {}
	# 2026-08-09 移动口径统一：BFS 原先"首个命中即返回"= 按**路线跳数**最短。
	# 但在 40×40 亚格世界里跳数少 ≠ 赶路时间短（一跳可能横跨 15 亚格 ≈ 90 天），
	# 会造成舍近求远。改为遍历完所有可达资源点后，按权威亚格耗时（SGS）择最近者。
	var here := Vector2i(int(character.subgrid_x), int(character.subgrid_y))
	var best: Dictionary = {}
	var best_cost: int = -1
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
				var target_loc: Variant = world_state.map_state.get_location(neighbor)
				if target_loc != null:
					var cost: int = SGS.travel_workload_minutes(
						here, Vector2i(int(target_loc.subgrid_x), int(target_loc.subgrid_y))
					)
					# tie-breaker 用 runtime_id 保证确定性（避免同耗时时依赖遍历顺序）
					if best_cost < 0 or cost < best_cost or (cost == best_cost and neighbor < int(best.get("resource_location_runtime_id", 0))):
						var first: Variant = world_state.map_state.get_route(first_route)
						var next_location: int = first.to_location_runtime_id if first.from_location_runtime_id == character.location_runtime_id else first.from_location_runtime_id
						best_cost = cost
						best = {
							"distance": first.distance,
							"route_runtime_id": first.runtime_id,
							"target_location_runtime_id": next_location,
							"resource_location_runtime_id": neighbor,
						}
			pending.append({"first_route": first_route, "location": neighbor})
	return best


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
		# 2) 启发式：朝目标方向最近的已知路线。
		# 2026-08-09 移动口径统一：接近度评分改用**亚格坐标**（40×40 权威网格）而非宏格 cell 坐标。
		# 旧实现用宏格曼哈顿距离，而 1 宏格 = 5 亚格，相邻地点大概率落在同一宏格 → score 恒为 0
		# → `score > best_score`(初始 0) 永不成立 → 启发式整体失效、追猎移动返回空。
		var target_location: Variant = world_state.map_state.get_location(target_location_id)
		if target_location == null:
			return {}
		var target_pos := Vector2i(int(target_location.subgrid_x), int(target_location.subgrid_y))
		var current_pos := Vector2i(int(character.subgrid_x), int(character.subgrid_y))
		var before_cost: int = SGS.travel_workload_minutes(current_pos, target_pos)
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
			var other_pos := Vector2i(int(other_location.subgrid_x), int(other_location.subgrid_y))
			# 走这一步后离目标少花多少赶路时间（正数=更近），用权威亚格耗时口径。
			var score: int = before_cost - SGS.travel_workload_minutes(other_pos, target_pos)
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


func _select_write_target(world_state: WorldState, character: Variant) -> Dictionary:
	# 抄录当前阶段池中已掌握的章（传布给他人/自存），确定性取最靠前章节。
	if _stage_books == null:
		return {}
	for entry: Dictionary in _stage_books.current_stage_entries(character):
		var ch: StringName = entry["chapter_id"]
		if character.cultivation_state.mastered_chapter_ids.has(ch):
			var ids: Array[StringName] = [ch]
			return {"chapter_ids": ids}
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


# G6 候选的目标择取模式（Pkg-3 P1：仅 deepen_bond 走「已知关系地点优先」，其余走陌生人）。
func _social_mode_for_step(decision: Variant, step: Variant) -> StringName:
	for strategy: Variant in decision.strategies:
		if strategy.runtime_id == int(step.strategy_runtime_id):
			return StringName(strategy.definition_id)
	return &""


func _select_social_movement(world_state: WorldState, character: Variant, prefer_known: bool = false) -> Dictionary:
	# 找一个"有其他活人且可通过已知路线到达"的地点作为社交目的地
	var current_location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	if current_location == null:
		return {}
	var route_ids: Array[int] = current_location.route_runtime_ids.duplicate()
	route_ids.sort()
	# 2026-08-09 移动口径统一：从"按路线 id 取首个有人处"改为"按权威亚格耗时择最近有人处"，
	# 避免为社交横跨半张图（40×40 世界里 1 跳可能 ≈ 90 天）。
	var here := Vector2i(int(character.subgrid_x), int(character.subgrid_y))
	# 深化关系（deepen_bond）：优先去「已有关系对象所在地点」（可达且仍有人）。
	if prefer_known:
		var known_target_ids: Array[int] = []
		for relationship: Variant in character.decision_state.relationships:
			if relationship.target_kind != &"character" or relationship.target_runtime_id <= 0:
				continue
			var target: Variant = world_state.characters.get_character(relationship.target_runtime_id)
			if target == null or target.life_state != &"alive":
				continue
			if target.location_runtime_id == character.location_runtime_id:
				continue  # 已同地，无需移动
			if not character.decision_state.cognition.known_location_runtime_ids.has(target.location_runtime_id):
				continue
			known_target_ids.append(target.location_runtime_id)
		if not known_target_ids.is_empty():
			var best: Dictionary = {}
			var best_cost: int = -1
			for target_id: int in known_target_ids:
				var target_loc: Variant = world_state.map_state.get_location(target_id)
				if target_loc == null:
					continue
				# 找一条已知可达路线（到该目标地点）
				var reachable_route_id := 0
				for route_runtime_id: int in route_ids:
					if not character.decision_state.cognition.known_route_runtime_ids.has(route_runtime_id):
						continue
					var route: Variant = world_state.map_state.get_route(route_runtime_id)
					if route == null:
						continue
					var other_id: int = route.to_location_runtime_id if route.from_location_runtime_id == character.location_runtime_id else route.from_location_runtime_id
					if other_id == target_id:
						reachable_route_id = route.runtime_id
						break
				if reachable_route_id <= 0:
					continue
				var cost: int = SGS.travel_workload_minutes(
					here, Vector2i(int(target_loc.subgrid_x), int(target_loc.subgrid_y))
				)
				if best_cost < 0 or cost < best_cost or (cost == best_cost and target_id < int(best.get("target_location_runtime_id", 0))):
					best_cost = cost
					best = {"distance": 1, "route_runtime_id": reachable_route_id, "target_location_runtime_id": target_id}
			if not best.is_empty():
				return best
	# 2026-08-12 C1 酒馆聚集强化：社交移动优先酒馆（龙蛇混杂的聚集地；散修初始驻留，人流汇点）。
	# 若角色已在酒馆则返回空（原地社交，由社交候选直接处理，无需移动）。
	if current_location.location_type == &"tavern":
		return {}
	var tavern_best: Dictionary = {}
	var tavern_cost: int = -1
	for route_runtime_id: int in route_ids:
		if not character.decision_state.cognition.known_route_runtime_ids.has(route_runtime_id):
			continue
		var route: Variant = world_state.map_state.get_route(route_runtime_id)
		if route == null:
			continue
		var target_id: int = route.to_location_runtime_id if route.from_location_runtime_id == character.location_runtime_id else route.from_location_runtime_id
		if not character.decision_state.cognition.known_location_runtime_ids.has(target_id):
			continue
		var target_loc: Variant = world_state.map_state.get_location(target_id)
		if target_loc == null or target_loc.location_type != &"tavern":
			continue
		var has_people := false
		for other_id: int in world_state.characters.get_runtime_ids_at_location(target_id):
			if other_id != character.runtime_id:
				has_people = true
				break
		if not has_people:
			continue
		var cost: int = SGS.travel_workload_minutes(
			here, Vector2i(int(target_loc.subgrid_x), int(target_loc.subgrid_y))
		)
		if tavern_cost < 0 or cost < tavern_cost or (cost == tavern_cost and target_id < int(tavern_best.get("target_location_runtime_id", 0))):
			tavern_cost = cost
			tavern_best = {"distance": 1, "route_runtime_id": route.runtime_id, "target_location_runtime_id": target_id}
	if not tavern_best.is_empty():
		return tavern_best
	var best: Dictionary = {}
	var best_cost: int = -1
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
		if not has_people:
			continue
		var target_loc: Variant = world_state.map_state.get_location(target_id)
		if target_loc == null:
			continue
		var cost: int = SGS.travel_workload_minutes(
			here, Vector2i(int(target_loc.subgrid_x), int(target_loc.subgrid_y))
		)
		if best_cost < 0 or cost < best_cost or (cost == best_cost and target_id < int(best.get("target_location_runtime_id", 0))):
			best_cost = cost
			best = {"distance": route.distance, "route_runtime_id": route.runtime_id, "target_location_runtime_id": target_id}
	return best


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
	# P3-B（2026-08-10）：在酒馆打探时，成功率提高（70%/30%），且传闻池按本宏格汇聚——
	# 酒馆是区域消息集散地，别处发生的事在这里也听得到，这是"人烟聚集点"效果的机制来源。
	if world_state == null or character == null:
		return false
	var gained := false
	var current_location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	var at_tavern: bool = current_location != null and current_location.location_type == &"tavern"
	var field: Variant = world_state.rumor_fields.get_field(character.location_runtime_id)
	if field != null or at_tavern:
		var rumors: Array[Dictionary] = (
			_collect_cell_rumors(world_state, current_location, TAVERN_RUMOR_POOL_SIZE)
			if at_tavern
			else field.get_recent_rumors(4)
		)
		var hear_threshold: int = TAVERN_HEAR_ROLL_THRESHOLD if at_tavern else DEFAULT_HEAR_ROLL_THRESHOLD
		var intel_threshold: int = TAVERN_INTEL_ROLL_THRESHOLD if at_tavern else DEFAULT_INTEL_ROLL_THRESHOLD
		var rumor_roll: int = world_state.draw_random_u32(&"combat_initiation") % 100
		if rumor_roll < hear_threshold and not rumors.is_empty():
			var rumor: Dictionary = rumors[rumor_roll % rumors.size()]
			character.decision_state.cognition.hear_rumor(world_state, character.runtime_id, rumor)
			gained = true
		# 具体情报：从传播场提取"谁持有某物"线索（与追猎/抢夺联动）
		var intel_roll: int = world_state.draw_random_u32(&"combat_initiation") % 100
		if intel_roll < intel_threshold:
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
	# P3-A 打通（2026-08-10）：打听消息时顺带打量同地之人的储物袋。
	# 背景：`scan_storage` 作业类型一直存在、结算分支也写好了，但**全代码库没有任何地方创建它**
	# ——它唯一可能的入口是空闲钩子 `_maybe_create_perception_job`，而那只做 investigate_trace，
	# 且 DEC-002 修复后空闲人月已归零。窥探因此是彻头彻尾的死代码。
	# 现在并入打听行为本身：你向人打听消息，本就会顺眼扫一下对方身上带着什么。
	# 这样窥探沿「需求→信息→线索→追猎→手段」链自然发生，且酒馆人多时自动放大。
	if _perception != null and world_state.characters != null:
		var others: Array[int] = []
		for other_id: int in world_state.characters.get_runtime_ids_at_location(character.location_runtime_id):
			if other_id == character.runtime_id:
				continue
			var other: Variant = world_state.characters.get_character(other_id)
			if other != null and other.life_state == &"alive":
				others.append(other_id)
		if not others.is_empty():
			others.sort()
			var pick_pool: Array[int] = others
			# 2026-08-12 缺陷#1-E 酒馆扫描加成：酒馆=牛仔猎场，窥探优先陌生人（未建立关系者），
			# 激活 scan_storage 的 add_known 桥（扫了=认识了）+ rumor 线索；非酒馆保持随机。
			var here: Variant = world_state.map_state.get_location(character.location_runtime_id)
			if here != null and here.location_type == &"tavern":
				var strangers: Array[int] = []
				for other_id: int in others:
					if not character.decision_state.cognition.known_character_runtime_ids.has(other_id):
						strangers.append(other_id)
				if not strangers.is_empty():
					pick_pool = strangers
			var pick: int = pick_pool[int(world_state.draw_random_u32(&"combat_initiation") % pick_pool.size())]
			var scan: Dictionary = _perception.scan_storage(world_state, character, pick)
			if bool(scan.get("accepted", false)):
				_event_specs.append_array(scan.get("event_specs", []))
				if bool(scan.get("detected", false)):
					gained = true
	character.livelihood_state.information_action_count += 1
	character.livelihood_state.last_result_code = &"information_action_completed"
	character.livelihood_state.version += 1
	return gained


func _cell_location_ids(world_state: WorldState, cell_runtime_id: int) -> Array[int]:
	# 地图在 bootstrap 后不再增删地点，宏格→地点索引可安全缓存（避免每次打探全图扫描）。
	if _cell_location_ids_cache.has(cell_runtime_id):
		return _cell_location_ids_cache[cell_runtime_id]
	var ids: Array[int] = []
	for loc_id: int in world_state.map_state.get_all_location_runtime_ids():
		var loc: Variant = world_state.map_state.get_location(loc_id)
		if loc != null and int(loc.cell_runtime_id) == cell_runtime_id:
			ids.append(loc_id)
	ids.sort()
	_cell_location_ids_cache[cell_runtime_id] = ids
	return ids


func _collect_cell_rumors(world_state: WorldState, tavern_location: Variant, max_count: int) -> Array[Dictionary]:
	# 酒馆传闻汇聚：把本宏格内所有地点的传播场并成一个池，按时间倒序取前 max_count 条。
	# 确定性：地点 id 升序遍历 + RumorFieldState._rumor_less 全序键排序，无 StringName 比较。
	var pooled: Array[Dictionary] = []
	if tavern_location == null:
		return pooled
	for loc_id: int in _cell_location_ids(world_state, int(tavern_location.cell_runtime_id)):
		var f: Variant = world_state.rumor_fields.get_field(loc_id)
		if f == null:
			continue
		for rumor: Dictionary in f.get_recent_rumors(max_count):
			pooled.append(rumor)
	pooled.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return RUMOR_FIELD_SCRIPT._rumor_less(b, a)
	)
	var result: Array[Dictionary] = []
	for rumor: Dictionary in pooled:
		if result.size() >= max_count:
			break
		result.append(rumor)
	return result


func _select_tavern_movement(world_state: WorldState, character: Variant) -> Dictionary:
	# P3-B 温和磁石：只有"想干活却无路可走"的信息兜底才会主动往酒馆走。
	# 限制：只认**本宏格**的酒馆、最多 2 跳（酒馆挂在本宏格旅行锚点上），
	# 避免为了打听消息横跨半张图——40×40 世界里一跳可能就是 90 天。
	var current: Variant = world_state.map_state.get_location(character.location_runtime_id)
	if current == null or current.location_type == &"tavern":
		return {}
	var cognition: Variant = character.decision_state.cognition
	var cell_id: int = int(current.cell_runtime_id)
	var here := Vector2i(int(character.subgrid_x), int(character.subgrid_y))
	var best: Dictionary = {}
	var best_cost: int = -1
	var pending: Array[Dictionary] = [{"first_route": 0, "location": character.location_runtime_id, "depth": 0}]
	var visited: Dictionary = {character.location_runtime_id: true}
	while not pending.is_empty():
		var entry: Dictionary = pending.pop_front()
		if int(entry["depth"]) >= TAVERN_SEEK_MAX_HOPS:
			continue
		var location: Variant = world_state.map_state.get_location(int(entry["location"]))
		if location == null:
			continue
		var route_ids: Array[int] = location.route_runtime_ids.duplicate()
		route_ids.sort()
		for route_runtime_id: int in route_ids:
			if not cognition.known_route_runtime_ids.has(route_runtime_id):
				continue
			var route: Variant = world_state.map_state.get_route(route_runtime_id)
			if route == null:
				continue
			var neighbor: int = route.to_location_runtime_id if route.from_location_runtime_id == location.runtime_id else route.from_location_runtime_id
			if visited.has(neighbor) or not cognition.known_location_runtime_ids.has(neighbor):
				continue
			visited[neighbor] = true
			var first_route: int = route_runtime_id if int(entry["first_route"]) == 0 else int(entry["first_route"])
			var neighbor_loc: Variant = world_state.map_state.get_location(neighbor)
			if neighbor_loc != null and neighbor_loc.location_type == &"tavern" and int(neighbor_loc.cell_runtime_id) == cell_id:
				var cost: int = SGS.travel_workload_minutes(
					here, Vector2i(int(neighbor_loc.subgrid_x), int(neighbor_loc.subgrid_y))
				)
				if best_cost < 0 or cost < best_cost or (cost == best_cost and neighbor < int(best.get("tavern_location_runtime_id", 0))):
					var first: Variant = world_state.map_state.get_route(first_route)
					if first != null:
						var next_location: int = first.to_location_runtime_id if first.from_location_runtime_id == character.location_runtime_id else first.from_location_runtime_id
						best_cost = cost
						best = {
							"distance": first.distance,
							"route_runtime_id": first.runtime_id,
							"target_location_runtime_id": next_location,
							"tavern_location_runtime_id": neighbor,
						}
			pending.append({"first_route": first_route, "location": neighbor, "depth": int(entry["depth"]) + 1})
	return best


func _resolve_resource_issues(decision: Variant) -> void:
	for issue: Variant in decision.issues:
		if issue.issue_type_id == &"issue_resource_bottleneck" and issue.is_active():
			issue.status = &"resolved"
			issue.close_reason_code = &"resource_target_reached"


func _resolve_wilderness_challenge(world_state: WorldState, character: Variant, job: Variant) -> Dictionary:
	var challenge: Dictionary = _challenge_template_by_id.get(job.challenge_definition_id, {})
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
				_deliver_challenge_drop(world_state, character, created_item_ids)
			elif fatal_ids.has(character.runtime_id):
				result_code = &"challenge_failed_dead"
				var death_result: Dictionary = _death.settle_death(world_state, character.runtime_id, &"wilderness_challenge_fatal", job.runtime_id)
				dropped_item_ids.assign(death_result.get("dropped_item_runtime_ids", []))
				_event_specs.append_array(death_result.get("event_specs", []))
			elif _combat_log_retreated(result.get("log", []), character.runtime_id):
				result_code = &"challenge_retreated"
			else:
				# 秘境险死：战斗落败但未撤退、非即死，按挑战表致命阈值掷骰——失败可致命（丰富死亡多样性，#95）
				var fatal_roll := int(world_state.draw_random_u32(&"wilderness_challenge") % 100)
				if fatal_roll < int(challenge["min_fatal_roll"]):
					result_code = &"challenge_failed_dead"
					var death_result: Dictionary = _death.settle_death(world_state, character.runtime_id, &"wilderness_challenge_fatal", job.runtime_id)
					dropped_item_ids.assign(death_result.get("dropped_item_runtime_ids", []))
					_event_specs.append_array(death_result.get("event_specs", []))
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
				_deliver_challenge_drop(world_state, character, created_item_ids)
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


## 挑战胜利交付：掉落池 roll + 消耗节点次数（掉落池经济 2026-08-08）。
func _deliver_challenge_drop(world_state: WorldState, character: Variant, created_item_ids: Array[int]) -> void:
	var node_location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	if node_location == null or node_location.remaining_uses <= 0:
		return
	var drop_result: Dictionary = _node_drop.roll(world_state, node_location, character)
	created_item_ids.assign(drop_result.get("items", []).map(func(item: Variant) -> int: return int(item.runtime_id)))
	var group: Dictionary = _node_drop.get_group(node_location)
	_node_drop.consume_use(world_state, node_location, group)
	character.livelihood_state.total_resource_units_gathered += int(drop_result.get("rice", 0))
	character.livelihood_state.version += 1


## 构造挑战 NPC：按挑战表 npc_realm_id 从战斗定义读属性 + 境界内置技能。
func _build_challenge_npc(world_state: WorldState, challenge: Dictionary) -> Dictionary:
	if world_state == null or world_state.combat_service == null or world_state.combat_service.get_definitions() == null:
		return {}
	var defs: RefCounted = world_state.combat_service.get_definitions()
	var npc_realm: StringName = StringName(challenge.get("npc_realm_id", "realm_fetal_breath"))
	var attrs: Dictionary = defs.base_attributes(npc_realm)
	# 挑战点属性波动（2026-08-09 难度精算定稿）：守卫守护宝藏、不死不休（不装撤退技能）。
	# 波动 0.88~1.08：守卫略弱于同境界修士为主（修士带功法技能有合理优势），偶有略强。
	# 实测（种子 271828）：同境界胜率 练气打b 83% / 筑基打a 53%，死亡率 0%；
	# 再调强守卫（≥0.92）则同境界胜率跌破 30%——确定性战斗对属性悬崖敏感，0.88~1.08 为平衡点。
	var wave: int = world_state.draw_random_u32(&"wilderness_challenge") % 201  # 0~200
	var discount := (880 + wave) / 1000.0  # 0.88 ~ 1.08
	var skills: Array[Dictionary] = []
	for skill: Dictionary in defs.realm_skills(npc_realm):
		# 挑战守卫守护宝藏、不死不休（2026-08-09 用户指令）：不装备撤退技能。
		if StringName(skill["effect_type"]) == &"retreat":
			continue
		skills.append({"skill_id": StringName(skill["skill_id"]), "cooldown_remaining": 0})
	return {
		"runtime_id": -1000 - int(challenge.get("difficulty", 0)),
		"name": "挑战守卫·%s" % String(challenge.get("display_name", "试炼")),
		"realm_id": String(npc_realm),
		"max_hp": int(float(attrs["max_hp"]) * discount),
		"current_hp": int(float(attrs["max_hp"]) * discount),
		"attack": int(float(attrs["attack"]) * discount),
		"defense": int(float(attrs["defense"]) * discount),
		"speed": int(attrs["speed"]),
		"max_mana": int(float(attrs["max_mana"]) * discount),
		"current_mana": int(float(attrs["max_mana"]) * discount),
		"mana_regen_per_tick": int(attrs["mana_regen_per_tick"]),
		"skills": skills,
		"is_incapacitated": false,
		"risk_taking": 50,
	}


func _combat_log_retreated(log: Array, character_runtime_id: int) -> bool:
	for entry: Dictionary in log:
		if int(entry.get("actor_id", 0)) == character_runtime_id and String(entry.get("msg", "")).contains("遁出战场"):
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


func _has_active_plan_step(decision: Variant) -> bool:
	for step: Variant in decision.rolling_plan_steps:
		if step.status in [&"planned", &"ready", &"in_progress"]:
			return true
	return false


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
