class_name OrganizationTaskExecutionService
extends RefCounted

const COMMITMENT_SCRIPT := preload("res://src/sim/state/characters/character_organization_task_commitment_state.gd")
const JOB_SCRIPT := preload("res://src/sim/state/characters/character_job_state.gd")
const DECISION_SERVICE_SCRIPT := preload("res://src/sim/organizations/organization_decision_service.gd")
const INTERACTION_SCRIPT := preload("res://src/sim/systems/phases/interaction_resolver.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const MINUTES_PER_STANDARD_DAY: int = 1440

var _decisions: RefCounted
var _interactions: RefCounted
var _item_definitions: Dictionary = {}  # item_id -> {is_stackable, max_stack, container_capacity}
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	_decisions = DECISION_SERVICE_SCRIPT.new(catalog)
	_errors.append_array(_decisions.get_errors())
	_interactions = INTERACTION_SCRIPT.new(catalog)
	if catalog != null:
		for row: Dictionary in catalog.get_csv_rows(&"item_definitions"):
			_item_definitions[StringName(row["item_id"])] = {
				"is_stackable": bool(row.get("is_stackable", false)),
				"max_stack": int(row.get("max_stack", 1)),
				"container_capacity": int(row.get("container_capacity", 0)),
			}


func get_errors() -> Array[String]:
	return _errors.duplicate()


func process_character(world_state: WorldState, character: Variant) -> Dictionary:
	var event_specs: Array[Dictionary] = []
	if character.life_state != &"alive":
		return {"errors": [] as Array[String], "event_specs": event_specs}
	var commitment: Variant = _active_commitment(character)
	if commitment == null:
		var response_result := _respond_to_delivered_task(world_state, character)
		event_specs.append_array(response_result.get("event_specs", []))
		commitment = response_result.get("commitment")
	if commitment != null and character.decision_state.foreground_job_runtime_id <= 0:
		var schedule_result := _schedule_next_task_job(world_state, character, commitment)
		if not schedule_result.get("errors", []).is_empty():
			return {"errors": schedule_result["errors"], "event_specs": event_specs}
	return {"errors": [] as Array[String], "event_specs": event_specs}


func complete_task_job(world_state: WorldState, character: Variant, job: Variant) -> Dictionary:
	var commitment: Variant = _find_commitment(character, job.source_task_commitment_runtime_id)
	var task: Variant = world_state.organizations.get_task(job.source_organization_task_runtime_id)
	if commitment == null or task == null or commitment.organization_task_runtime_id != task.runtime_id:
		return {"succeeded": false, "result_code": &"task_commitment_missing", "event_specs": [] as Array[Dictionary]}
	if job.job_type == &"move":
		var is_war_task: bool = task.task_type == &"war_attack" or task.task_type == &"war_defend"
		if is_war_task and character.location_runtime_id == task.source_location_runtime_id and commitment.stage == &"travel_to_pickup":
			# S5：战争任务——抵达大阵即驻守参战（commitment 保持 active，等战争结算；不标完成）。
			commitment.last_result_code = &"war_standing_at_array"
			commitment.revision += 1
		elif character.location_runtime_id == task.source_location_runtime_id and commitment.stage == &"travel_to_pickup":
			commitment.stage = &"pickup"
			commitment.last_result_code = &"arrived_at_pickup_location"
			commitment.revision += 1
		elif character.location_runtime_id == task.target_location_runtime_id and commitment.stage == &"return_to_target":
			commitment.stage = &"deliver"
			commitment.last_result_code = &"arrived_at_delivery_location"
			commitment.revision += 1
		return {"succeeded": true, "result_code": &"task_movement_completed", "event_specs": [] as Array[Dictionary]}
	if job.job_type == &"organization_task_pickup":
		if task.task_type == &"recruit_disciple":
			return _complete_recruit_task(world_state, character, task, commitment)
		return _complete_pickup(world_state, character, task, commitment)
	if job.job_type == &"organization_task_deliver":
		return _complete_delivery(world_state, character, task, commitment)
	return {"succeeded": false, "result_code": &"unsupported_task_job", "event_specs": [] as Array[Dictionary]}


func _respond_to_delivered_task(world_state: WorldState, character: Variant) -> Dictionary:
	var organization: Variant = world_state.organizations.get_organization(character.organization_runtime_id)
	if organization == null:
		return {"commitment": null, "event_specs": [] as Array[Dictionary]}
	var slots: Array = organization.task_participant_slots.duplicate()
	slots.sort_custom(func(left: RefCounted, right: RefCounted) -> bool: return left.runtime_id < right.runtime_id)
	for slot: RefCounted in slots:
		if slot.status != &"delivered" or not slot.delivered_character_runtime_ids.has(character.runtime_id):
			continue
		# 开放招募：任一合格成员均可认领（claim 以 slot.status→claimed 原子化，先到先得）。
		# 原口径只允许 delivered[0] 认领，而该成员常为忙碌的宗主，导致任务数月无人接而卡死。
		var task: Variant = world_state.organizations.get_task(slot.task_runtime_id)
		if task == null or task.status != &"delivered":
			continue
		var is_war_task: bool = task.task_type == &"war_attack" or task.task_type == &"war_defend"
		var commitment := COMMITMENT_SCRIPT.new()
		commitment.runtime_id = world_state.allocate_runtime_id()
		commitment.organization_task_runtime_id = task.runtime_id
		commitment.participant_slot_runtime_id = slot.runtime_id
		commitment.character_runtime_id = character.runtime_id
		commitment.response = &"accepted"
		commitment.execution_stance = &"best_effort"
		commitment.stage = &"travel_to_pickup"
		commitment.accepted_sim_tick = world_state.absolute_sim_tick
		commitment.stance_selected_sim_tick = world_state.absolute_sim_tick
		commitment.last_result_code = &"task_accepted_with_best_effort_stance"
		character.decision_state.organization_task_commitments.append(commitment)
		character.decision_state.organization_task_commitment_runtime_ids.append(commitment.runtime_id)
		character.decision_state.organization_task_commitment_runtime_ids.sort()
		character.decision_state.decision_state_version += 1
		slot.assigned_character_runtime_id = character.runtime_id
		slot.status = &"claimed"
		slot.last_result_code = &"candidate_accepted_task"
		slot.revision += 1
		if is_war_task:
			# S5：war 任务每成员独立 slot，认领后 task 保持 delivered——其他人继续可认领，全员可参战。
			task.last_result_code = &"participant_accepted"
			task.revision += 2
		else:
			task.status = &"in_progress"
			task.last_result_code = &"participant_accepted"
			task.revision += 2
		return {
			"commitment": commitment,
			"event_specs": [
				_event_spec(&"organization_task_response_recorded", character.runtime_id, task.runtime_id, &"task_accepted"),
				_event_spec(&"organization_task_stance_selected", character.runtime_id, task.runtime_id, &"best_effort_stance_selected"),
			],
		}
	return {"commitment": null, "event_specs": [] as Array[Dictionary]}


func _schedule_next_task_job(world_state: WorldState, character: Variant, commitment: Variant) -> Dictionary:
	var task: Variant = world_state.organizations.get_task(commitment.organization_task_runtime_id)
	if task == null:
		return {"errors": [] as Array[String]}
	# S5：war 任务认领后保持 delivered（多人可认领），排工不受 in_progress 限制。
	var is_war_task: bool = task.task_type == &"war_attack" or task.task_type == &"war_defend"
	if not is_war_task and task.status != &"in_progress":
		return {"errors": [] as Array[String]}
	var job_type: StringName = &""
	var target_location_runtime_id := 0
	var route_runtime_id := 0
	var workload := MINUTES_PER_STANDARD_DAY
	# S5：战争任务（war_attack/war_defend）——source/target 均为大阵，成员移动至大阵即"驻守参战"。
	# 到达后 commitment 保持 active（驻守大阵），不派新 job、不标完成——战争期间成员留阵，
	# 每月 _advance_war 的"在场即参战"才能持续累计 participant_damage；奖励由战争结算统一发放。
	if commitment.stage == &"travel_to_pickup":
		if character.location_runtime_id == task.source_location_runtime_id:
			if task.task_type == &"war_attack" or task.task_type == &"war_defend":
				commitment.last_result_code = &"war_standing_at_array"
				commitment.revision += 1
				return {"errors": [] as Array[String]}
			commitment.stage = &"pickup"
		else:
			var movement := _next_route(world_state, character.location_runtime_id, task.source_location_runtime_id)
			if movement.is_empty():
				# 目标地点不可达：本月跳过不派工（非致命），下月空闲窗口重试；避免升级为整阶段失败。
				return {"errors": [] as Array[String]}
			job_type = &"move"
			target_location_runtime_id = int(movement["target_location_runtime_id"])
			route_runtime_id = int(movement["route_runtime_id"])
	if commitment.stage == &"pickup":
		job_type = &"organization_task_pickup"
	elif commitment.stage == &"return_to_target":
		if character.location_runtime_id == task.target_location_runtime_id:
			commitment.stage = &"deliver"
		else:
			var movement := _next_route(world_state, character.location_runtime_id, task.target_location_runtime_id)
			if movement.is_empty():
				# 目标地点不可达：本月跳过不派工（非致命），下月空闲窗口重试；避免升级为整阶段失败。
				return {"errors": [] as Array[String]}
			job_type = &"move"
			target_location_runtime_id = int(movement["target_location_runtime_id"])
			route_runtime_id = int(movement["route_runtime_id"])
	if commitment.stage == &"deliver":
		job_type = &"organization_task_deliver"
	if job_type.is_empty():
		return {"errors": [] as Array[String]}
	# 6B.4：组织任务的移动同样以亚格为权威——工作量由亚格路径耗时换算（与计划驱动移动同一口径），
	# 并记录起止亚格供逐段推进与在途位置表达。此处刻意不再使用 route.distance。
	var travel_start := Vector2i(character.subgrid_x, character.subgrid_y)
	var travel_goal := travel_start
	if job_type == &"move" and target_location_runtime_id > 0:
		var hop_location: Variant = world_state.map_state.get_location(target_location_runtime_id)
		if hop_location == null:
			return {"errors": ["任务人物的移动目标地点不存在。"]}
		travel_goal = Vector2i(hop_location.subgrid_x, hop_location.subgrid_y)
		workload = SGS.travel_workload_minutes(travel_start, travel_goal)
	var job := JOB_SCRIPT.new()
	job.runtime_id = world_state.allocate_runtime_id()
	job.job_type = job_type
	job.source_organization_task_runtime_id = task.runtime_id
	job.source_task_commitment_runtime_id = commitment.runtime_id
	job.status = &"running"
	job.workload = workload
	job.created_sim_tick = world_state.absolute_sim_tick
	job.started_sim_tick = world_state.absolute_sim_tick
	job.last_update_sim_tick = world_state.absolute_sim_tick
	job.expected_completion_sim_tick = world_state.absolute_sim_tick + workload
	job.interrupt_policy = &"checkpoint"
	job.origin_location_runtime_id = character.location_runtime_id
	job.target_location_runtime_id = target_location_runtime_id
	job.route_runtime_id = route_runtime_id
	job.travel_start_x = travel_start.x
	job.travel_start_y = travel_start.y
	job.travel_goal_x = travel_goal.x
	job.travel_goal_y = travel_goal.y
	character.decision_state.jobs.append(job)
	character.decision_state.foreground_job_runtime_id = job.runtime_id
	character.decision_state.decision_state_version += 1
	return {"errors": [] as Array[String]}


func _complete_pickup(world_state: WorldState, character: Variant, task: Variant, commitment: Variant) -> Dictionary:
	var item: Variant = world_state.items.get_item(task.target_item_runtime_id)
	if character.location_runtime_id != task.source_location_runtime_id or item == null or item.location_runtime_id != task.source_location_runtime_id:
		return {"succeeded": false, "result_code": &"pickup_time_space_invalid", "event_specs": [] as Array[Dictionary]}
	item.location_runtime_id = 0
	item.owner_character_runtime_id = character.runtime_id
	commitment.stage = &"return_to_target"
	commitment.picked_up_sim_tick = world_state.absolute_sim_tick
	commitment.last_result_code = &"reserved_item_picked_up"
	commitment.revision += 1
	return {"succeeded": true, "result_code": &"reserved_item_picked_up", "event_specs": [_event_spec(&"organization_task_item_picked_up", character.runtime_id, task.runtime_id, &"reserved_item_picked_up")]}


func _complete_recruit_task(world_state: WorldState, character: Variant, task: Variant, commitment: Variant) -> Dictionary:
	# 招募任务完成：招募者（宗门成员）已抵达目标散修所在地，游说其自愿入宗。
	var tchar: Variant = world_state.characters.get_character(task.target_character_runtime_id)
	if tchar == null or tchar.life_state != &"alive" or int(tchar.organization_runtime_id) != 0:
		# 目标已不可用（死亡/入宗/消失）：任务立即失败并释放承诺，避免悬挂到 deadline。
		return _fail_recruit_task(world_state, task, commitment, &"recruit_target_no_longer_available")
	if character.location_runtime_id != task.source_location_runtime_id:
		return {"succeeded": false, "result_code": &"recruit_not_at_target_location", "event_specs": [] as Array[Dictionary]}
	var my_org: int = int(character.organization_runtime_id)
	var org: Variant = world_state.organizations.get_organization(my_org)
	if org == null:
		return {"succeeded": false, "result_code": &"recruit_org_missing", "event_specs": [] as Array[Dictionary]}
	# 说服交互：入宗是目标散修意愿的结果（庇护/功法/安全动机 + 熟悉度 + 随机扰动），非硬指派。
	var persuade_result: Dictionary = _interactions.persuade_join(world_state, character, tchar, org)
	if not bool(persuade_result.get("accepted", false)):
		_record_recruit_refusal(world_state, task, tchar)
		return _fail_recruit_task(world_state, task, commitment, &"recruit_persuasion_rejected")
	tchar.organization_runtime_id = my_org
	if my_org not in org.member_character_runtime_ids:
		org.member_character_runtime_ids.append(tchar.runtime_id)
	var tcog: Variant = tchar.decision_state.cognition if (tchar.decision_state != null and tchar.decision_state.cognition != null) else null
	if tcog != null:
		tcog.add_known_organization(my_org)
		tcog.version += 1
	commitment.stage = &"completed"
	commitment.status = &"fulfilled"
	commitment.delivered_sim_tick = world_state.absolute_sim_tick
	commitment.last_result_code = &"recruit_persuaded"
	commitment.revision += 1
	var recruit_event: Dictionary = {
		"actor_ids": [character.runtime_id],
		"event_type": &"character_recruited_to_organization",
		"payload": {
			"recruiter_runtime_id": character.runtime_id,
			"character_runtime_id": tchar.runtime_id,
			"organization_runtime_id": my_org,
			"location_runtime_id": tchar.location_runtime_id,
			"month_index": world_state.flow_state.month_index,
		},
		"priority": 30,
		"result_code": "voluntary_recruit_accepted",
		"target_ids": [my_org, tchar.runtime_id],
	}
	# 入门贡礼：新弟子敬献 1 枚灵石入宗门基地库存（组织归属），供宗门商店上架、成员以点券购回（回笼闭环）。
	var gift_runtime_id := _create_recruit_gift(world_state, org)
	var gift_events: Array[Dictionary] = []
	if gift_runtime_id > 0:
		gift_events.append({
			"actor_ids": [tchar.runtime_id],
			"event_type": &"organization_recruit_gift_donated",
			"payload": {
				"character_runtime_id": tchar.runtime_id,
				"item_runtime_id": gift_runtime_id,
				"organization_runtime_id": my_org,
			},
			"priority": 44,
			"result_code": &"recruit_gift_donated",
			"target_ids": [my_org, gift_runtime_id],
		})
	var reward_events: Array[Dictionary] = _evaluate_and_close(world_state, character, task)
	return {
		"succeeded": true,
		"result_code": &"recruit_completed",
		"event_specs": [recruit_event] + gift_events + reward_events,
	}


# 招募目标不可用（死亡/入宗/消失）：任务立即失败并释放承诺，避免悬挂任务堆积（健康审计≥24月）。
func _fail_recruit_task(world_state: WorldState, task: Variant, commitment: Variant, result_code: StringName) -> Dictionary:
	task.status = &"failed"
	task.last_result_code = result_code
	task.closed_sim_tick = world_state.absolute_sim_tick
	task.revision += 1
	commitment.stage = &"failed"
	commitment.status = &"released"
	commitment.last_result_code = result_code
	commitment.revision += 1
	return {"succeeded": false, "result_code": result_code, "event_specs": [] as Array[Dictionary]}


# 招募被拒：关闭本次"批准招募该目标"的决议（授权耗尽），并在来源议题上记录拒绝冷却，
# 供事务服务月度刷新时更换目标，避免宗门反复纠缠同一散修。
func _record_recruit_refusal(world_state: WorldState, task: Variant, tchar: Variant) -> void:
	var decision: Variant = world_state.organizations.get_decision(task.source_decision_runtime_id)
	if decision == null:
		return
	_decisions.cancel_decision(world_state, decision.runtime_id, &"recruit_target_refused")
	var issue: Variant = world_state.organizations.get_issue(decision.source_issue_runtime_id)
	if issue == null:
		return
	var refused: Array = issue.evidence.get("refused_candidate_runtime_ids", [])
	var already := false
	for entry: Dictionary in refused:
		if int(entry.get("runtime_id", 0)) == tchar.runtime_id:
			already = true
			break
	if not already:
		refused.append({"runtime_id": tchar.runtime_id, "refused_sim_tick": world_state.absolute_sim_tick})
		issue.evidence["refused_candidate_runtime_ids"] = refused
		issue.revision += 1


# 入门贡礼：在宗门基地创建/合并 1 枚灵石（组织归属），供商店上架回笼点券。
# 合并口径与领地经济 _create_or_merge_item 一致：基地已有未预留的组织归属灵石则堆叠，否则新建。
func _create_recruit_gift(world_state: WorldState, organization: Variant) -> int:
	var definition: Dictionary = _item_definitions.get(&"item_spirit_stone", {})
	if definition.is_empty():
		return 0
	var location_runtime_id: int = organization.base_location_runtime_id
	if location_runtime_id <= 0:
		return 0
	var quantity := 1
	if bool(definition["is_stackable"]):
		for existing: Variant in world_state.items.get_items_at_location(location_runtime_id):
			if existing.definition_id == &"item_spirit_stone" and existing.claimant_kind == &"organization" \
					and existing.claimant_runtime_id == organization.runtime_id \
					and existing.reserved_trade_runtime_id == 0 and existing.reserved_job_runtime_id == 0 \
					and existing.quantity + quantity <= int(definition["max_stack"]):
				existing.quantity += quantity
				return existing.runtime_id
	var item := ITEM_SCRIPT.new()
	item.runtime_id = world_state.allocate_runtime_id()
	item.definition_id = &"item_spirit_stone"
	item.quantity = quantity
	item.location_runtime_id = location_runtime_id
	item.claimant_kind = &"organization"
	item.claimant_runtime_id = organization.runtime_id
	item.is_stackable = bool(definition["is_stackable"])
	item.max_stack = int(definition["max_stack"])
	item.container_capacity = int(definition["container_capacity"])
	item.created_sim_tick = world_state.absolute_sim_tick
	return item.runtime_id if world_state.items.add(item) else 0


func _complete_delivery(world_state: WorldState, character: Variant, task: Variant, commitment: Variant) -> Dictionary:
	var item: Variant = world_state.items.get_item(task.target_item_runtime_id)
	if character.location_runtime_id != task.target_location_runtime_id or item == null or item.owner_character_runtime_id != character.runtime_id:
		return {"succeeded": false, "result_code": &"delivery_time_space_or_ownership_invalid", "event_specs": [] as Array[Dictionary]}
	if task.task_type == &"territory_establishment":
		var target_cell: Variant = world_state.map_state.get_cell(task.target_cell_runtime_id)
		var organization: Variant = world_state.organizations.get_organization(task.organization_runtime_id)
		if target_cell == null or organization == null or target_cell.owner_organization_runtime_id > 0:
			return {"succeeded": false, "result_code": &"territory_target_no_longer_unowned", "event_specs": [] as Array[Dictionary]}
		if organization.territory_cell_runtime_ids.size() >= 10:
			return {"succeeded": false, "result_code": &"organization_territory_limit_reached", "event_specs": [] as Array[Dictionary]}
		# 批次3 / 3D：扩地一次性建设费是固定成本，不可部分支付。
		# 履行（claim）前必须足额校验——池不足则任务失败（不 claim、不扣款），等池攒够或超时释放。
		var expansion_cost := _territory_expansion_cost(world_state, task)
		if expansion_cost > 0 and int(organization.resources.get("immortal_rice_units", 0)) < expansion_cost:
			return {"succeeded": false, "result_code": &"territory_rice_pool_insufficient", "event_specs": [] as Array[Dictionary]}
		var occupied := 0
		for cell_data: Dictionary in world_state.map_state.to_canonical_dict()["cells"]:
			if int(cell_data["owner_organization_runtime_id"]) > 0: occupied += 1
		if (occupied + 1) * 100 > world_state.map_state.get_cell_count() * 40:
			return {"succeeded": false, "result_code": &"world_territory_coverage_limit_reached", "event_specs": [] as Array[Dictionary]}
		if not world_state.organizations.claim_unowned_cell(organization.runtime_id, target_cell, world_state.absolute_sim_tick, task.runtime_id):
			return {"succeeded": false, "result_code": &"territory_claim_commit_failed", "event_specs": [] as Array[Dictionary]}
	item.owner_character_runtime_id = 0
	item.location_runtime_id = task.target_location_runtime_id
	task.status = &"completed"
	task.last_result_code = &"reserved_item_delivered"
	task.revision += 1
	commitment.stage = &"completed"
	commitment.status = &"fulfilled"
	commitment.delivered_sim_tick = world_state.absolute_sim_tick
	commitment.last_result_code = &"task_delivery_completed"
	commitment.revision += 1
	var reward_events: Array[Dictionary] = _evaluate_and_close(world_state, character, task)
	var territory_events: Array[Dictionary] = []
	if task.task_type == &"territory_establishment":
		territory_events.append(_territory_event_spec(character.runtime_id, task.runtime_id, _territory_expansion_cost(world_state, task)))
	return {
		"succeeded": true,
		"result_code": &"task_delivery_completed",
		"event_specs": [
			_event_spec(&"organization_task_completed", character.runtime_id, task.runtime_id, &"reserved_item_delivered"),
			_event_spec(&"organization_task_evaluated", character.runtime_id, task.runtime_id, &"outcome_rewarded_no_responsibility_penalty"),
		] + reward_events + territory_events,
	}


func _evaluate_and_close(world_state: WorldState, character: Variant, task: Variant) -> Array[Dictionary]:
	var organization: Variant = world_state.organizations.get_organization(task.organization_runtime_id)
	var outcome_evaluation_id := world_state.allocate_runtime_id()
	var responsibility_evaluation_id := world_state.allocate_runtime_id()
	task.outcome_evaluation = {
		"completion_ratio": 100,
		"evaluation_runtime_id": outcome_evaluation_id,
		"merit_award": task.base_merit_value,
		"contribution_award": task.base_contribution_points,
		"result_code": "objective_fully_completed",
		"sim_tick": world_state.absolute_sim_tick,
	}
	task.responsibility_evaluation = {
		"evaluation_runtime_id": responsibility_evaluation_id,
		"merit_penalty": 0,
		"contribution_penalty": 0,
		"result_code": "no_observable_breach",
		"sim_tick": world_state.absolute_sim_tick,
	}
	var character_key := str(character.runtime_id)
	organization.merit_value_by_character[character_key] = int(organization.merit_value_by_character.get(character_key, 0)) + task.base_merit_value
	organization.contribution_points_by_character[character_key] = int(organization.contribution_points_by_character.get(character_key, 0)) + task.base_contribution_points
	for account_data: Dictionary in [
		{"account_kind": "merit_value", "amount": task.base_merit_value},
		{"account_kind": "contribution_points", "amount": task.base_contribution_points},
	]:
		var entry_runtime_id := world_state.allocate_runtime_id()
		organization.task_account_entries.append({
			"account_kind": account_data["account_kind"],
			"amount": account_data["amount"],
			"character_runtime_id": character.runtime_id,
			"evaluation_runtime_id": outcome_evaluation_id,
			"organization_runtime_id": organization.runtime_id,
			"runtime_id": entry_runtime_id,
			"sim_tick": world_state.absolute_sim_tick,
			"task_runtime_id": task.runtime_id,
		})
		task.account_entry_runtime_ids.append(entry_runtime_id)
	task.status = &"evaluated"
	task.revision += 1
	var decision: Variant = world_state.organizations.get_decision(task.source_decision_runtime_id)
	if decision != null:
		_decisions.fulfill_decision(world_state, decision.runtime_id)
		_decisions.close_decision(world_state, decision.runtime_id)
		var issue: Variant = world_state.organizations.get_issue(decision.source_issue_runtime_id)
		if issue != null:
			issue.status = &"resolved"
			issue.close_reason_code = &"territory_established" if task.task_type == &"territory_establishment" else (&"recruit_completed" if task.task_type == &"recruit_disciple" else &"transport_task_completed")
			issue.revision += 1
	task.status = &"closed"
	task.closed_sim_tick = world_state.absolute_sim_tick
	task.last_result_code = &"task_evaluated_and_closed"
	task.revision += 1
	# 3C：任务仙稻报酬（转移支付闭环）——宗门池 → 完成者；
	# 池不足按 min(reward, pool) 降发 + deferred_task_reward_rice 台账 + 事件，绝不负数。
	var reward_events: Array[Dictionary] = []
	var reward: int = int(task.reward_rice)
	if reward > 0:
		var pool: int = int(organization.resources.get("immortal_rice_units", 0))
		var paid: int = mini(reward, pool)
		if paid > 0:
			character.cultivation_state.immortal_rice_units = int(character.cultivation_state.immortal_rice_units) + paid
		var owed: int = reward - paid
		if owed > 0:
			organization.resources["deferred_task_reward_rice"] = int(organization.resources.get("deferred_task_reward_rice", 0)) + owed
			reward_events.append(_reward_event_spec(&"organization_task_reward_deferred", character.runtime_id, task.runtime_id, &"task_reward_deferred_insufficient_pool", paid, owed))
		else:
			reward_events.append(_reward_event_spec(&"organization_task_reward_paid", character.runtime_id, task.runtime_id, &"task_reward_paid", paid, 0))
		organization.resources["immortal_rice_units"] = pool - paid
	# 批次4 / 4A：任务点券发行——只随合法任务完成发生（本函数仅在任务完成结算路径被调用，取消/失败不发行）。
	var token_reward: int = int(task.token_reward)
	if token_reward > 0:
		character.cultivation_state.token_units = int(character.cultivation_state.token_units) + token_reward
		reward_events.append(_token_issue_event_spec(character.runtime_id, task.runtime_id, token_reward))
	return reward_events


func _next_route(world_state: WorldState, from_location_runtime_id: int, destination_runtime_id: int) -> Dictionary:
	if from_location_runtime_id == destination_runtime_id:
		return {}
	var pending: Array[Dictionary] = [{"first_route": 0, "location": from_location_runtime_id}]
	var visited: Dictionary = {from_location_runtime_id: true}
	while not pending.is_empty():
		var entry: Dictionary = pending.pop_front()
		var location: Variant = world_state.map_state.get_location(int(entry["location"]))
		if location == null:
			continue
		var route_ids: Array[int] = location.route_runtime_ids.duplicate()
		route_ids.sort()
		for route_runtime_id: int in route_ids:
			var route: Variant = world_state.map_state.get_route(route_runtime_id)
			var neighbor: int = route.to_location_runtime_id if route.from_location_runtime_id == location.runtime_id else route.from_location_runtime_id
			if visited.has(neighbor):
				continue
			visited[neighbor] = true
			var first_route: int = route_runtime_id if int(entry["first_route"]) == 0 else int(entry["first_route"])
			if neighbor == destination_runtime_id:
				var first: Variant = world_state.map_state.get_route(first_route)
				var target: int = first.to_location_runtime_id if first.from_location_runtime_id == from_location_runtime_id else first.from_location_runtime_id
				return {"distance": first.distance, "route_runtime_id": first.runtime_id, "target_location_runtime_id": target}
			pending.append({"first_route": first_route, "location": neighbor})
	return {}


func _active_commitment(character: Variant) -> Variant:
	for commitment: Variant in character.decision_state.organization_task_commitments:
		if commitment.status == &"active":
			return commitment
	return null


func _find_commitment(character: Variant, runtime_id: int) -> Variant:
	for commitment: Variant in character.decision_state.organization_task_commitments:
		if commitment.runtime_id == runtime_id:
			return commitment
	return null


func _event_spec(event_type: StringName, character_runtime_id: int, task_runtime_id: int, result_code: StringName) -> Dictionary:
	return {
		"actor_ids": [character_runtime_id],
		"event_type": event_type,
		"payload": {"character_runtime_id": character_runtime_id, "task_runtime_id": task_runtime_id},
		"priority": 45,
		"result_code": result_code,
		"target_ids": [task_runtime_id],
	}


func _reward_event_spec(event_type: StringName, character_runtime_id: int, task_runtime_id: int, result_code: StringName, paid_rice: int, owed_rice: int) -> Dictionary:
	return {
		"actor_ids": [character_runtime_id],
		"event_type": event_type,
		"payload": {"character_runtime_id": character_runtime_id, "task_runtime_id": task_runtime_id, "paid_rice": paid_rice, "owed_rice": owed_rice},
		"priority": 45,
		"result_code": result_code,
		"target_ids": [task_runtime_id],
	}


# 批次3 / 3D：从任务授权预留中取扩地建设费（rice_amount 预留金额）。
func _territory_expansion_cost(world_state: WorldState, task: Variant) -> int:
	for reservation_id: int in task.authorized_reservation_runtime_ids:
		var reservation: Variant = world_state.organizations.get_reservation(reservation_id)
		if reservation != null and reservation.reservation_kind == &"rice_amount":
			return int(reservation.amount)
	return 0


func _territory_event_spec(character_runtime_id: int, task_runtime_id: int, expansion_rice: int) -> Dictionary:
	return {
		"actor_ids": [character_runtime_id],
		"event_type": "territory_claimed",
		"payload": {"character_runtime_id": character_runtime_id, "task_runtime_id": task_runtime_id, "expansion_rice": expansion_rice},
		"priority": 44,
		"result_code": "formation_core_delivered_and_cell_claimed",
		"target_ids": [task_runtime_id],
	}


func _token_issue_event_spec(character_runtime_id: int, task_runtime_id: int, token_amount: int) -> Dictionary:
	return {
		"actor_ids": [character_runtime_id],
		"event_type": "organization_task_token_issued",
		"payload": {"character_runtime_id": character_runtime_id, "task_runtime_id": task_runtime_id, "token_amount": token_amount},
		"priority": 45,
		"result_code": "task_token_issued",
		"target_ids": [task_runtime_id],
	}
