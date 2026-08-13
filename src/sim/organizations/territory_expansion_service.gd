class_name TerritoryExpansionService
extends RefCounted

const REPORT_SCRIPT := preload("res://src/sim/state/organizations/organization_report_state.gd")
const ISSUE_SCRIPT := preload("res://src/sim/state/organizations/organization_issue_state.gd")
const DECISION_SCRIPT := preload("res://src/sim/state/organizations/organization_decision_state.gd")
const RESERVATION_SCRIPT := preload("res://src/sim/state/organizations/organization_reservation_state.gd")
const TASK_SCRIPT := preload("res://src/sim/state/organizations/organization_task_state.gd")
const SLOT_SCRIPT := preload("res://src/sim/state/organizations/organization_task_participant_slot_state.gd")
const JOB_SCRIPT := preload("res://src/sim/state/characters/character_job_state.gd")
const AUTHORITY_SCRIPT := preload("res://src/sim/organizations/organization_authority_service.gd")
const MINUTES_PER_STANDARD_DAY: int = 1440
const MANAGEMENT_WORKLOAD: int = 2 * MINUTES_PER_STANDARD_DAY
const DEADLINE_TICKS: int = 24 * 30 * MINUTES_PER_STANDARD_DAY
const EXPANSION_RICE_COST: int = 120  # B 锚 rise 修复：原 500 过高致 establish 决策仙稻预留不足、领地从不扩张；降至 120 让成熟组织稳定扩地（peak 可达 ≥3）
const MAX_ORGANIZATION_CELLS: int = 10
const MAP_OCCUPANCY_PERCENT_LIMIT: int = 40
const EXPANSION_START_SIM_TICK: int = 12 * 30 * MINUTES_PER_STANDARD_DAY

var _authority: RefCounted
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	_authority = AUTHORITY_SCRIPT.new(catalog)
	_errors.append_array(_authority.get_errors())


func get_errors() -> Array[String]:
	return _errors.duplicate()


func process_organization(world_state: WorldState, organization: Variant) -> Dictionary:
	var event_specs: Array[Dictionary] = []
	if world_state.absolute_sim_tick < EXPANSION_START_SIM_TICK:
		return {"errors": [] as Array[String], "event_specs": event_specs}
	if _has_open_territory_task(organization) or _has_open_territory_decision(organization):
		var publish_result := _publish_if_ready(world_state, organization)
		event_specs.append_array(publish_result.get("event_specs", []))
		return {"errors": publish_result.get("errors", []), "event_specs": event_specs}
	var target_cell: Variant = _select_target_cell(world_state, organization)
	if target_cell == null:
		return {"errors": [] as Array[String], "event_specs": event_specs}
	var core: Variant = _formation_core_at_base(world_state, organization)
	if core == null:
		return {"errors": [] as Array[String], "event_specs": event_specs}
	var issue: Variant = _get_or_create_issue(world_state, organization, target_cell, event_specs)
	if issue == null or issue.status != &"new":
		return {"errors": [] as Array[String], "event_specs": event_specs}
	var decision_result := _create_decision(world_state, organization, issue, target_cell, core)
	event_specs.append_array(decision_result.get("event_specs", []))
	return {"errors": decision_result.get("errors", []), "event_specs": event_specs}


func _get_or_create_issue(world_state: WorldState, organization: Variant, target_cell: Variant, event_specs: Array[Dictionary]) -> Variant:
	var merge_key := "establish_territory|cell:%d" % target_cell.runtime_id
	for issue: RefCounted in organization.issues:
		if issue.merge_key == merge_key and issue.is_active():
			return issue
	var report := REPORT_SCRIPT.new()
	report.runtime_id = world_state.allocate_runtime_id()
	report.definition_id = StringName("territory_opportunity_%d_%d" % [organization.runtime_id, target_cell.runtime_id])
	report.organization_runtime_id = organization.runtime_id
	report.domain_id = &"territory_external_action"
	report.reporter_character_runtime_id = organization.manager_character_runtime_id
	report.recipient_appointment_runtime_id = _manager_appointment_id(organization)
	report.subject_kind = &"location"
	report.subject_runtime_id = target_cell.storage_location_runtime_id
	report.fact_summary_code = &"adjacent_unowned_cell_available"
	report.created_sim_tick = world_state.absolute_sim_tick
	report.sent_sim_tick = world_state.absolute_sim_tick
	report.delivered_sim_tick = world_state.absolute_sim_tick
	report.expires_sim_tick = world_state.absolute_sim_tick + DEADLINE_TICKS
	report.status = &"delivered"
	if not world_state.organizations.add_report(organization.runtime_id, report):
		return null
	var issue := ISSUE_SCRIPT.new()
	issue.runtime_id = world_state.allocate_runtime_id()
	issue.organization_runtime_id = organization.runtime_id
	issue.merge_key = merge_key
	issue.issue_type_id = &"establish_unowned_territory"
	issue.domain_id = &"territory_external_action"
	issue.subject_kind = &"location"
	issue.subject_runtime_id = target_cell.storage_location_runtime_id
	issue.priority_tier = &"planned"
	issue.first_seen_sim_tick = world_state.absolute_sim_tick
	issue.last_seen_sim_tick = world_state.absolute_sim_tick
	issue.deadline_sim_tick = report.expires_sim_tick
	issue.source_report_runtime_ids = [report.runtime_id]
	issue.eligible_candidates = [{"candidate_id": "approve_territory_establishment", "target_cell_runtime_id": target_cell.runtime_id}]
	issue.rejected_candidates = [{"candidate_id": "direct_ownership_change", "reason_code": "physical_establishment_required"}]
	issue.evidence = {"target_cell_runtime_id": target_cell.runtime_id, "target_location_runtime_id": target_cell.storage_location_runtime_id}
	issue.manager_explanation = {"reason_code": "adjacent_unowned_cell_and_core_available", "source_report_runtime_id": report.runtime_id}
	issue.last_reason_code = &"adjacent_unowned_cell_available"
	if not world_state.organizations.add_issue(organization.runtime_id, issue):
		return null
	event_specs.append(_event_spec(&"organization_issue_created", organization.manager_character_runtime_id, issue.runtime_id, &"territory_issue_registered", [organization.runtime_id, issue.runtime_id]))
	return issue


func _create_decision(world_state: WorldState, organization: Variant, issue: Variant, target_cell: Variant, core: Variant) -> Dictionary:
	var manager: Variant = world_state.characters.get_character(organization.manager_character_runtime_id)
	var appointment_id := _manager_appointment_id(organization)
	if manager == null or manager.life_state != &"alive" or manager.decision_state.foreground_job_runtime_id > 0 or appointment_id <= 0:
		return {"errors": [] as Array[String], "event_specs": [] as Array[Dictionary]}
	if not _authority.has_permission(organization, manager.runtime_id, &"form_decisions") or not _authority.has_permission(organization, manager.runtime_id, &"approve_budget"):
		return {"errors": ["宗门%d管理者缺少领地决议权限。" % organization.runtime_id], "event_specs": [] as Array[Dictionary]}
	var alive_members := 0
	for mid: int in organization.member_character_runtime_ids:
		var m: Variant = world_state.characters.get_character(mid)
		if m != null and m.life_state == &"alive":
			alive_members += 1
	var current_rice := int(organization.resources.get("immortal_rice_units", 0))
	# 扩张门槛放宽（B 锚 rise）：仙稻达标 或 组织成熟(存活成员≥3)皆放行；
	# 成熟组织靠成员生产持续积累仙稻，放宽硬性仙稻门槛以活化兴亡弧。
	var rice_to_reserve := mini(EXPANSION_RICE_COST, maxi(current_rice, 1))
	if current_rice < EXPANSION_RICE_COST and alive_members < 3:
		return {"errors": [] as Array[String], "event_specs": [] as Array[Dictionary]}
	# 领地任务的阵基必定在宗门基地；优先指派距离阵基最近的可用成员，
	# 避免把一个本可在基地完成的取件任务交给远端成员，造成不必要的长途往返。
	var participant_id := _select_participant(world_state, organization, manager.runtime_id, core.location_runtime_id)
	if participant_id <= 0:
		return {"errors": [] as Array[String], "event_specs": [] as Array[Dictionary]}
	var decision := DECISION_SCRIPT.new()
	decision.runtime_id = world_state.allocate_runtime_id()
	decision.organization_runtime_id = organization.runtime_id
	decision.source_issue_runtime_id = issue.runtime_id
	decision.decision_type = &"establish_territory"
	decision.candidate_id = &"approve_territory_establishment"
	decision.proposer_character_runtime_id = manager.runtime_id
	decision.proposer_appointment_runtime_id = appointment_id
	decision.approver_character_runtime_id = manager.runtime_id
	decision.approver_appointment_runtime_id = appointment_id
	decision.permission_basis_ids = [&"approve_budget", &"form_decisions", &"reserve_items"]
	decision.reason_code = &"selected_adjacent_unowned_cell"
	decision.budget_amount = 0  # 扩地费改用 rice_amount 预留（从仙稻池出），不再占 management_budget_units
	decision.management_workload = MANAGEMENT_WORKLOAD
	decision.created_sim_tick = world_state.absolute_sim_tick
	decision.deadline_sim_tick = world_state.absolute_sim_tick + DEADLINE_TICKS
	decision.management_job_runtime_id = world_state.allocate_runtime_id()
	var reservations: Array[RefCounted] = [
		_make_reservation(world_state, decision, &"character_slot", "character_slot:%d" % participant_id, &"character", participant_id, 1, true),
		_make_reservation(world_state, decision, &"item_exclusive", "item:%d" % core.runtime_id, &"item", core.runtime_id, 1, true),
		_make_reservation(world_state, decision, &"rice_amount", "rice:%d:decision:%d" % [organization.runtime_id, decision.runtime_id], &"organization", organization.runtime_id, rice_to_reserve, false),
		_make_reservation(world_state, decision, &"management_time", "management_time:%d" % manager.runtime_id, &"character", manager.runtime_id, MANAGEMENT_WORKLOAD, true, &"active"),
	]
	for reservation: RefCounted in reservations:
		decision.reservation_runtime_ids.append(reservation.runtime_id)
	var job := JOB_SCRIPT.new()
	job.runtime_id = decision.management_job_runtime_id
	job.job_type = &"organization_management"
	job.source_organization_decision_runtime_id = decision.runtime_id
	job.status = &"running"
	job.workload = MANAGEMENT_WORKLOAD
	job.created_sim_tick = world_state.absolute_sim_tick
	job.started_sim_tick = world_state.absolute_sim_tick
	job.last_update_sim_tick = world_state.absolute_sim_tick
	job.expected_completion_sim_tick = world_state.absolute_sim_tick + MANAGEMENT_WORKLOAD
	job.interrupt_policy = &"locked"
	job.origin_location_runtime_id = manager.location_runtime_id
	var validation_errors: Array[String] = decision.validate("宗门%d" % organization.runtime_id)
	validation_errors.append_array(job.validate("人物%d" % manager.runtime_id))
	for reservation: RefCounted in reservations:
		validation_errors.append_array(reservation.validate("宗门%d" % organization.runtime_id))
	if not validation_errors.is_empty():
		return {"errors": validation_errors, "event_specs": [] as Array[Dictionary]}
	for reservation: RefCounted in reservations:
		if not _reservation_key_is_available(organization, reservation.reservation_key):
			return {"errors": [] as Array[String], "event_specs": [] as Array[Dictionary]}
	if not world_state.organizations.add_decision(organization.runtime_id, decision):
		return {"errors": ["领地决议加入权威集合失败。"], "event_specs": [] as Array[Dictionary]}
	for reservation: RefCounted in reservations:
		if not world_state.organizations.add_reservation(organization.runtime_id, reservation):
			return {"errors": ["领地决议预留加入权威集合失败。"], "event_specs": [] as Array[Dictionary]}
	manager.decision_state.jobs.append(job)
	manager.decision_state.foreground_job_runtime_id = job.runtime_id
	manager.decision_state.decision_state_version += 1
	issue.status = &"in_progress"
	issue.revision += 1
	return {"errors": [] as Array[String], "event_specs": [_event_spec(&"organization_decision_drafted", manager.runtime_id, decision.runtime_id, &"territory_decision_awaiting_management", [organization.runtime_id, decision.runtime_id])]}


func _publish_if_ready(world_state: WorldState, organization: Variant) -> Dictionary:
	if _has_open_territory_task(organization):
		return {"errors": [] as Array[String], "event_specs": [] as Array[Dictionary]}
	var decision: Variant = null
	for candidate: RefCounted in organization.decisions:
		if candidate.decision_type == &"establish_territory" and candidate.status == &"active":
			decision = candidate
			break
	if decision == null:
		return {"errors": [] as Array[String], "event_specs": [] as Array[Dictionary]}
	var character_id := 0
	var core_id := 0
	var reservation_ids: Array[int] = []
	for reservation_id: int in decision.reservation_runtime_ids:
		var reservation: Variant = world_state.organizations.get_reservation(reservation_id)
		if reservation == null or (reservation.reservation_kind != &"management_time" and reservation.status != &"active"):
			# 被预留的人物战死、物品易主等会让预留在决议等待期内失效。
			# 这是活世界的合法状态迁移（尤其在致命冲突常态化之后），不是流水线故障：优雅中止决议、下月重规划。
			return _abort_decision(world_state, organization, decision, &"reserved_subject_lost")
		if reservation.reservation_kind == &"management_time":
			continue
		reservation_ids.append(reservation.runtime_id)
		if reservation.reservation_kind == &"character_slot": character_id = reservation.subject_runtime_id
		if reservation.reservation_kind == &"item_exclusive": core_id = reservation.subject_runtime_id
	var issue: Variant = world_state.organizations.get_issue(decision.source_issue_runtime_id)
	var target_cell_id := int(issue.evidence.get("target_cell_runtime_id", 0))
	var target_cell: Variant = world_state.map_state.get_cell(target_cell_id)
	var core: Variant = world_state.items.get_item(core_id)
	if target_cell == null or target_cell.owner_organization_runtime_id > 0 or core == null or core.location_runtime_id <= 0:
		# 目标格被他人先占、阵基被夺或损毁：同样是世界演化的正常结果，中止本次扩地而非报错。
		return _abort_decision(world_state, organization, decision, &"territory_target_or_core_lost")
	var task := TASK_SCRIPT.new()
	task.runtime_id = world_state.allocate_runtime_id()
	task.organization_runtime_id = organization.runtime_id
	task.source_decision_runtime_id = decision.runtime_id
	task.template_id = &"establish_unowned_territory"
	task.task_type = &"territory_establishment"
	task.publication_mode = &"assigned"
	task.task_scope = &"single"
	task.publisher_character_runtime_id = organization.manager_character_runtime_id
	task.publisher_appointment_runtime_id = _manager_appointment_id(organization)
	task.permission_basis_ids = [&"publish_tasks"]
	task.objective_code = &"deliver_core_and_establish_territory"
	task.target_item_runtime_id = core.runtime_id
	task.source_location_runtime_id = core.location_runtime_id
	task.target_location_runtime_id = target_cell.storage_location_runtime_id
	task.target_cell_runtime_id = target_cell.runtime_id
	task.authorized_reservation_runtime_ids.assign(reservation_ids)
	task.required_slot_count = 1
	task.base_merit_value = 30
	task.base_contribution_points = 30
	task.outcome_rule_id = &"territory_claimed_after_core_delivery"
	task.responsibility_rule_id = &"responsibility_by_observable_breach"
	task.created_sim_tick = world_state.absolute_sim_tick
	task.published_sim_tick = world_state.absolute_sim_tick
	task.delivered_sim_tick = world_state.absolute_sim_tick
	task.deadline_sim_tick = decision.deadline_sim_tick
	task.status = &"delivered"
	task.revision = 3
	task.last_result_code = &"territory_task_published_and_delivered"
	var slot := SLOT_SCRIPT.new()
	slot.runtime_id = world_state.allocate_runtime_id()
	slot.organization_runtime_id = organization.runtime_id
	slot.task_runtime_id = task.runtime_id
	slot.role_id = &"founder"
	slot.publication_mode = &"assigned"
	slot.assigned_character_runtime_id = character_id
	slot.eligible_character_runtime_ids = [character_id]
	slot.delivered_character_runtime_ids = [character_id]
	slot.status = &"delivered"
	slot.created_sim_tick = world_state.absolute_sim_tick
	slot.delivered_sim_tick = world_state.absolute_sim_tick
	slot.revision = 2
	slot.last_result_code = &"territory_task_notice_delivered"
	task.participant_slot_runtime_ids = [slot.runtime_id]
	var validation_errors: Array[String] = task.validate("宗门%d" % organization.runtime_id)
	validation_errors.append_array(slot.validate("宗门%d" % organization.runtime_id))
	if not validation_errors.is_empty():
		return {"errors": validation_errors, "event_specs": [] as Array[Dictionary]}
	world_state.organizations.add_task(organization.runtime_id, task)
	world_state.organizations.add_task_slot(organization.runtime_id, slot)
	return {"errors": [] as Array[String], "event_specs": [_event_spec(&"organization_task_published", organization.manager_character_runtime_id, task.runtime_id, &"territory_task_published_and_delivered", [organization.runtime_id, task.runtime_id, target_cell.runtime_id])]}


func _select_target_cell(world_state: WorldState, organization: Variant) -> Variant:
	if organization.territory_cell_runtime_ids.size() >= MAX_ORGANIZATION_CELLS:
		return null
	var occupied := 0
	for cell_data: Dictionary in world_state.map_state.to_canonical_dict()["cells"]:
		if int(cell_data["owner_organization_runtime_id"]) > 0: occupied += 1
	if (occupied + 1) * 100 > world_state.map_state.get_cell_count() * MAP_OCCUPANCY_PERCENT_LIMIT:
		return null
	var candidates: Array = []
	for territory_id: int in organization.territory_cell_runtime_ids:
		var owned: Variant = world_state.map_state.get_cell(territory_id)
		for offset: Vector2i in [Vector2i(-1, 0), Vector2i(0, -1), Vector2i(0, 1), Vector2i(1, 0)]:
			var cell: Variant = world_state.map_state.get_cell_by_coordinate(owned.x + offset.x, owned.y + offset.y)
			if cell != null and cell.owner_organization_runtime_id == 0 and not candidates.has(cell):
				candidates.append(cell)
	candidates.sort_custom(func(left: Variant, right: Variant) -> bool: return String(left.definition_id) < String(right.definition_id))
	return null if candidates.is_empty() else candidates[0]


func _formation_core_at_base(world_state: WorldState, organization: Variant) -> Variant:
	for item: Variant in world_state.items.get_items_at_location(organization.base_location_runtime_id):
		if item.definition_id == &"item_formation_core" and item.claimant_kind == &"organization" and item.claimant_runtime_id == organization.runtime_id and item.reserved_trade_runtime_id == 0 and item.reserved_job_runtime_id == 0:
			var reserved := false
			for reservation: RefCounted in organization.reservations:
				if reservation.reservation_kind == &"item_exclusive" and reservation.subject_runtime_id == item.runtime_id and reservation.is_blocking(): reserved = true
			if not reserved: return item
	return null

func _select_participant(world_state: WorldState, organization: Variant, manager_runtime_id: int, preferred_location_runtime_id: int = 0) -> int:
	var ids: Array[int] = organization.member_character_runtime_ids.duplicate()
	ids.sort()
	var candidates: Array[Dictionary] = []
	for character_id: int in ids:
		var character: Variant = world_state.characters.get_character(character_id)
		if character == null or character.life_state != &"alive" or character.runtime_id == manager_runtime_id:
			continue
		if character.decision_state.foreground_job_runtime_id > 0 or not _reservation_key_is_available(organization, "character_slot:%d" % character.runtime_id):
			continue
		var distance := _shortest_route_distance(world_state, character.location_runtime_id, preferred_location_runtime_id)
		candidates.append({"character_runtime_id": character.runtime_id, "distance": distance if distance >= 0 else 2147483647})
	if candidates.is_empty():
		return 0
	candidates.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		var left_distance := int(left["distance"])
		var right_distance := int(right["distance"])
		if left_distance != right_distance:
			return left_distance < right_distance
		return int(left["character_runtime_id"]) < int(right["character_runtime_id"])
	)
	return int(candidates[0]["character_runtime_id"])


func _shortest_route_distance(world_state: WorldState, from_location_runtime_id: int, destination_location_runtime_id: int) -> int:
	if destination_location_runtime_id <= 0 or from_location_runtime_id == destination_location_runtime_id:
		return 0
	if from_location_runtime_id <= 0:
		return -1
	var pending: Array[Dictionary] = [{"location_runtime_id": from_location_runtime_id, "distance": 0}]
	var best_distance: Dictionary = {from_location_runtime_id: 0}
	while not pending.is_empty():
		var current: Dictionary = pending.pop_front()
		var current_location_id := int(current["location_runtime_id"])
		var current_distance := int(current["distance"])
		if current_location_id == destination_location_runtime_id:
			return current_distance
		var location: Variant = world_state.map_state.get_location(current_location_id)
		if location == null:
			continue
		var route_ids: Array[int] = location.route_runtime_ids.duplicate()
		route_ids.sort()
		for route_runtime_id: int in route_ids:
			var route: Variant = world_state.map_state.get_route(route_runtime_id)
			if route == null:
				continue
			var neighbor_id: int = route.to_location_runtime_id if route.from_location_runtime_id == current_location_id else route.from_location_runtime_id
			var next_distance := current_distance + int(route.distance)
			if not best_distance.has(neighbor_id) or next_distance < int(best_distance[neighbor_id]):
				best_distance[neighbor_id] = next_distance
				_insert_pending_sorted(pending, {"location_runtime_id": neighbor_id, "distance": next_distance})
	return -1


## 开集二分插入：维护 pending 始终按 distance 升序，pop_front 即最小。
## 取代每轮全量 sort_custom 重排（PERF-002）。
func _insert_pending_sorted(pending: Array, item: Dictionary) -> void:
	var lo: int = 0
	var hi: int = pending.size()
	while lo < hi:
		var mid: int = int((lo + hi) / 2)
		if int(pending[mid]["distance"]) < int(item["distance"]):
			lo = mid + 1
		else:
			hi = mid
	pending.insert(lo, item)


func _reservation_key_is_available(organization: Variant, reservation_key: String) -> bool:
	for reservation: RefCounted in organization.reservations:
		if reservation.reservation_key == reservation_key and reservation.is_blocking():
			return false
	return true


func _manager_appointment_id(organization: Variant) -> int:
	for appointment: RefCounted in organization.position_appointments:
		if appointment.status == &"active" and appointment.holder_character_runtime_id == organization.manager_character_runtime_id:
			return appointment.runtime_id
	return 0


func _has_open_territory_decision(organization: Variant) -> bool:
	for decision: RefCounted in organization.decisions:
		if decision.decision_type == &"establish_territory" and decision.is_open(): return true
	return false


func _has_open_territory_task(organization: Variant) -> bool:
	for task: RefCounted in organization.tasks:
		if task.task_type == &"territory_establishment" and task.is_open(): return true
	return false


func _make_reservation(world_state: WorldState, decision: Variant, kind: StringName, key: String, subject_kind: StringName, subject_id: int, amount: int, exclusive: bool, status: StringName = &"proposed") -> RefCounted:
	var reservation := RESERVATION_SCRIPT.new()
	reservation.runtime_id = world_state.allocate_runtime_id()
	reservation.organization_runtime_id = decision.organization_runtime_id
	reservation.decision_runtime_id = decision.runtime_id
	reservation.reservation_kind = kind
	reservation.reservation_key = key
	reservation.subject_kind = subject_kind
	reservation.subject_runtime_id = subject_id
	reservation.amount = amount
	reservation.exclusive = exclusive
	reservation.period_start_sim_tick = world_state.absolute_sim_tick
	reservation.period_end_sim_tick = decision.deadline_sim_tick
	reservation.status = status
	reservation.created_sim_tick = world_state.absolute_sim_tick
	reservation.activated_sim_tick = world_state.absolute_sim_tick if status == &"active" else -1
	reservation.last_result_code = &"territory_reservation_created"
	return reservation


# 领地决议在“已立项、待发布任务”窗口内可能被外部世界变化打断（预留人物战死、阵基易主、目标格被先占）。
# 统一按“失败并释放”收口：决议置 failed、阻塞预留全部释放、管理 Job 取消、来源议题作废，
# 使宗门下一个月能重新观察世界并重新立项。返回空错误，绝不中断月度流水线。
func _abort_decision(world_state: WorldState, organization: Variant, decision: Variant, reason_code: StringName) -> Dictionary:
	decision.status = &"failed"
	decision.closed_sim_tick = world_state.absolute_sim_tick
	decision.last_result_code = reason_code
	decision.revision += 1
	for reservation_id: int in decision.reservation_runtime_ids:
		var reservation: Variant = world_state.organizations.get_reservation(reservation_id)
		if reservation != null and reservation.is_blocking():
			reservation.status = &"released"
			reservation.ended_sim_tick = world_state.absolute_sim_tick
			reservation.last_result_code = reason_code
			reservation.revision += 1
	var approver: Variant = world_state.characters.get_character(decision.approver_character_runtime_id)
	if approver != null:
		for job: Variant in approver.decision_state.jobs:
			if job.runtime_id != decision.management_job_runtime_id or job.status != &"running":
				continue
			job.status = &"cancelled"
			job.result_code = reason_code
			job.revision += 1
			if approver.decision_state.foreground_job_runtime_id == job.runtime_id:
				approver.decision_state.foreground_job_runtime_id = 0
			approver.decision_state.decision_state_version += 1
	var issue: Variant = world_state.organizations.get_issue(decision.source_issue_runtime_id)
	if issue != null and issue.is_active():
		issue.status = &"invalid"
		issue.close_reason_code = reason_code
		issue.last_reason_code = reason_code
		issue.revision += 1
	var specs: Array[Dictionary] = [_event_spec(
		&"organization_decision_aborted",
		organization.manager_character_runtime_id,
		decision.runtime_id,
		reason_code,
		[organization.runtime_id, decision.runtime_id]
	)]
	return {"errors": [] as Array[String], "event_specs": specs}


func _event_spec(event_type: StringName, actor_id: int, subject_id: int, result_code: StringName, target_ids: Array) -> Dictionary:
	return {"actor_ids": [actor_id], "event_type": event_type, "payload": {"subject_runtime_id": subject_id}, "priority": 44, "result_code": result_code, "target_ids": target_ids}
