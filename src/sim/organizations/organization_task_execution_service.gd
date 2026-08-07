class_name OrganizationTaskExecutionService
extends RefCounted

const COMMITMENT_SCRIPT := preload("res://src/sim/state/characters/character_organization_task_commitment_state.gd")
const JOB_SCRIPT := preload("res://src/sim/state/characters/character_job_state.gd")
const DECISION_SERVICE_SCRIPT := preload("res://src/sim/organizations/organization_decision_service.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")
const MINUTES_PER_STANDARD_DAY: int = 1440

var _decisions: RefCounted
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	_decisions = DECISION_SERVICE_SCRIPT.new(catalog)
	_errors.append_array(_decisions.get_errors())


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
		if character.location_runtime_id == task.source_location_runtime_id and commitment.stage == &"travel_to_pickup":
			commitment.stage = &"pickup"
			commitment.last_result_code = &"arrived_at_pickup_location"
			commitment.revision += 1
		elif character.location_runtime_id == task.target_location_runtime_id and commitment.stage == &"return_to_target":
			commitment.stage = &"deliver"
			commitment.last_result_code = &"arrived_at_delivery_location"
			commitment.revision += 1
		return {"succeeded": true, "result_code": &"task_movement_completed", "event_specs": [] as Array[Dictionary]}
	if job.job_type == &"organization_task_pickup":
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
		if slot.publication_mode == &"open_recruitment" and character.runtime_id != slot.delivered_character_runtime_ids[0]:
			continue
		var task: Variant = world_state.organizations.get_task(slot.task_runtime_id)
		if task == null or task.status != &"delivered":
			continue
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
	if task == null or task.status != &"in_progress":
		return {"errors": [] as Array[String]}
	var job_type: StringName = &""
	var target_location_runtime_id := 0
	var route_runtime_id := 0
	var workload := MINUTES_PER_STANDARD_DAY
	if commitment.stage == &"travel_to_pickup":
		if character.location_runtime_id == task.source_location_runtime_id:
			commitment.stage = &"pickup"
		else:
			var movement := _next_route(world_state, character.location_runtime_id, task.source_location_runtime_id)
			if movement.is_empty():
				return {"errors": ["任务人物无法找到前往领取地点的路线。"]}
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
				return {"errors": ["任务人物无法找到前往交付地点的路线。"]}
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
			issue.close_reason_code = &"territory_established" if task.task_type == &"territory_establishment" else &"transport_task_completed"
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
