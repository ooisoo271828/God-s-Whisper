class_name OrganizationDecisionService
extends RefCounted

const DEFINITION_FILE_ID: StringName = &"organization_decision_definitions"
const DECISION_SCRIPT := preload("res://src/sim/state/organizations/organization_decision_state.gd")
const RESERVATION_SCRIPT := preload("res://src/sim/state/organizations/organization_reservation_state.gd")
const JOB_SCRIPT := preload("res://src/sim/state/characters/character_job_state.gd")
const AUTHORITY_SCRIPT := preload("res://src/sim/organizations/organization_authority_service.gd")
const AFFAIR_SCRIPT := preload("res://src/sim/organizations/organization_affair_service.gd")
const MINUTES_PER_STANDARD_DAY: int = 1440

var _definitions: Dictionary = {}
var _authority: RefCounted
var _affairs: RefCounted
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	_authority = AUTHORITY_SCRIPT.new(catalog)
	_affairs = AFFAIR_SCRIPT.new(catalog)
	_errors.append_array(_authority.get_errors())
	_errors.append_array(_affairs.get_errors())
	if catalog == null:
		_errors.append("宗门决议服务缺少配置目录。")
		return
	for row: Dictionary in catalog.get_csv_rows(DEFINITION_FILE_ID):
		_register_definition(row)
	if not _definitions.has(&"propose_transport_to_main_base"):
		_errors.append("M3.3缺少功法书转运决议候选。")


func get_errors() -> Array[String]:
	return _errors.duplicate()


func process_organization(world_state: WorldState, organization: Variant) -> Dictionary:
	var errors: Array[String] = []
	var drafted_decision_ids: Array[int] = []
	expire_due_reservations(world_state, organization)
	var rejection_reasons: Array[String] = []
	for issue: RefCounted in _affairs.get_active_issues_in_priority_order(organization):
		if _open_decision_for_issue(organization, issue.runtime_id) != null:
			continue
		for candidate: Dictionary in issue.eligible_candidates:
			var result := propose_decision_for_issue(
				world_state, organization, issue, StringName(candidate.get("candidate_id", "")), organization.manager_character_runtime_id
			)
			errors.append_array(result.get("errors", []))
			if bool(result.get("created", false)):
				drafted_decision_ids.append(int(result["decision_runtime_id"]))
				break
			for raw_reason: Variant in result.get("rejection_reasons", []):
				var reason := String(raw_reason)
				if not rejection_reasons.has(reason):
					rejection_reasons.append(reason)
		if not drafted_decision_ids.is_empty():
			break
	rejection_reasons.sort()
	organization.last_decision_review = {
		"drafted_decision_runtime_ids": drafted_decision_ids.duplicate(),
		"rejection_reasons": rejection_reasons,
		"reviewed_sim_tick": world_state.absolute_sim_tick,
	}
	return {"drafted_decision_ids": drafted_decision_ids, "errors": errors}


func propose_decision_for_issue(world_state: WorldState, organization: Variant, issue: Variant, candidate_id: StringName, requested_actor_runtime_id: int) -> Dictionary:
	var rejection_reasons: Array[String] = []
	if world_state == null or organization == null or issue == null or not issue.is_active():
		return _rejected("invalid_issue_or_world")
	if issue.organization_runtime_id != organization.runtime_id or _open_decision_for_issue(organization, issue.runtime_id) != null:
		return _rejected("issue_already_has_open_decision")
	var definition: Dictionary = _definitions.get(candidate_id, {})
	if definition.is_empty():
		return _rejected("unsupported_decision_candidate")
	var is_recruit := candidate_id == &"propose_recruit_disciple"
	if not is_recruit and (candidate_id != &"propose_transport_to_main_base" or issue.issue_type_id != &"transport_important_item"):
		return _rejected("unsupported_decision_candidate")
	if is_recruit and issue.issue_type_id != &"recruit_disciple":
		return _rejected("unsupported_decision_candidate")
	var authority_result := _find_authorized_appointment(world_state, organization, requested_actor_runtime_id, definition["required_permission_ids"])
	if authority_result.is_empty():
		return _rejected("authorized_manager_unavailable")
	var actor_runtime_id := int(authority_result["character_runtime_id"])
	var actor: Variant = world_state.characters.get_character(actor_runtime_id)
	var item: Variant = null
	if not is_recruit:
		item = world_state.items.get_item(issue.subject_runtime_id)
		if item == null:
			return _rejected("decision_item_missing")
		if _has_blocking_reservation_key(organization, "item:%d" % item.runtime_id):
			return _rejected("item_already_reserved")
	if actor.decision_state.foreground_job_runtime_id > 0:
		return _rejected("manager_foreground_job_busy")
	var selected_character_runtime_id := _select_available_member(world_state, organization, actor_runtime_id)
	if selected_character_runtime_id <= 0:
		return _rejected("no_available_member_slot")
	var budget_amount := int(definition["budget_amount"])
	if _available_budget(organization) < budget_amount:
		return _rejected("insufficient_management_budget")

	var decision := DECISION_SCRIPT.new()
	decision.runtime_id = world_state.allocate_runtime_id()
	decision.organization_runtime_id = organization.runtime_id
	decision.source_issue_runtime_id = issue.runtime_id
	decision.decision_type = StringName(definition["decision_type"])
	decision.candidate_id = candidate_id
	decision.proposer_character_runtime_id = actor_runtime_id
	decision.proposer_appointment_runtime_id = int(authority_result["appointment_runtime_id"])
	decision.approver_character_runtime_id = actor_runtime_id
	decision.approver_appointment_runtime_id = int(authority_result["appointment_runtime_id"])
	decision.permission_basis_ids.assign(definition["required_permission_ids"])
	decision.reason_code = &"selected_only_legal_recruit_candidate" if is_recruit else &"selected_only_legal_transport_candidate"
	decision.budget_amount = budget_amount
	decision.management_workload = int(definition["management_workload_days"]) * MINUTES_PER_STANDARD_DAY
	decision.created_sim_tick = world_state.absolute_sim_tick
	decision.deadline_sim_tick = mini(issue.deadline_sim_tick, world_state.absolute_sim_tick + int(definition["reservation_duration_days"]) * MINUTES_PER_STANDARD_DAY) if issue.deadline_sim_tick >= 0 else world_state.absolute_sim_tick + int(definition["reservation_duration_days"]) * MINUTES_PER_STANDARD_DAY
	decision.management_job_runtime_id = world_state.allocate_runtime_id()

	var reservations: Array[RefCounted] = [
		_make_reservation(world_state, decision, &"character_slot", "character_slot:%d" % selected_character_runtime_id, &"character", selected_character_runtime_id, 1, true, &"proposed"),
	]
	if not is_recruit:
		reservations.append(_make_reservation(world_state, decision, &"item_exclusive", "item:%d" % item.runtime_id, &"item", item.runtime_id, 1, true, &"proposed"))
	reservations.append(_make_reservation(world_state, decision, &"budget_amount", "budget:%d:decision:%d" % [organization.runtime_id, decision.runtime_id], &"organization", organization.runtime_id, budget_amount, false, &"proposed"))
	reservations.append(_make_reservation(world_state, decision, &"management_time", "management_time:%d" % actor_runtime_id, &"character", actor_runtime_id, decision.management_workload, true, &"active"))
	for reservation: RefCounted in reservations:
		decision.reservation_runtime_ids.append(reservation.runtime_id)
	var job := JOB_SCRIPT.new()
	job.runtime_id = decision.management_job_runtime_id
	job.job_type = &"organization_management"
	job.source_organization_decision_runtime_id = decision.runtime_id
	job.status = &"running"
	job.workload = decision.management_workload
	job.created_sim_tick = world_state.absolute_sim_tick
	job.started_sim_tick = world_state.absolute_sim_tick
	job.last_update_sim_tick = world_state.absolute_sim_tick
	job.expected_completion_sim_tick = world_state.absolute_sim_tick + job.workload
	job.interrupt_policy = &"locked"
	job.origin_location_runtime_id = actor.location_runtime_id

	var validation_errors: Array[String] = decision.validate("宗门%d" % organization.runtime_id)
	validation_errors.append_array(job.validate("人物%d" % actor_runtime_id))
	for reservation: RefCounted in reservations:
		validation_errors.append_array(reservation.validate("宗门%d" % organization.runtime_id))
	if not validation_errors.is_empty():
		return {"created": false, "decision_runtime_id": 0, "errors": validation_errors, "rejection_reasons": rejection_reasons}
	if not world_state.organizations.add_decision(organization.runtime_id, decision):
		return {"created": false, "decision_runtime_id": 0, "errors": ["宗门决议加入权威集合失败。"], "rejection_reasons": rejection_reasons}
	for reservation: RefCounted in reservations:
		if not world_state.organizations.add_reservation(organization.runtime_id, reservation):
			return {"created": false, "decision_runtime_id": decision.runtime_id, "errors": ["宗门预留加入权威集合失败。"], "rejection_reasons": rejection_reasons}
	actor.decision_state.jobs.append(job)
	actor.decision_state.foreground_job_runtime_id = job.runtime_id
	actor.decision_state.decision_state_version += 1
	issue.status = &"in_progress"
	issue.revision += 1
	return {"created": true, "decision_runtime_id": decision.runtime_id, "errors": [] as Array[String], "rejection_reasons": rejection_reasons}


func activate_after_management_job(world_state: WorldState, decision_runtime_id: int, actor_runtime_id: int, job_runtime_id: int) -> Dictionary:
	var decision: Variant = world_state.organizations.get_decision(decision_runtime_id)
	if decision == null or decision.status != &"draft" or decision.approver_character_runtime_id != actor_runtime_id or decision.management_job_runtime_id != job_runtime_id:
		return {"activated": false, "errors": ["管理Job与待激活决议不匹配。"]}
	decision.status = &"approved"
	decision.approved_sim_tick = world_state.absolute_sim_tick
	decision.revision += 1
	decision.status = &"active"
	decision.activated_sim_tick = world_state.absolute_sim_tick
	decision.last_result_code = &"management_job_completed"
	decision.revision += 1
	for reservation_runtime_id: int in decision.reservation_runtime_ids:
		var reservation: Variant = world_state.organizations.get_reservation(reservation_runtime_id)
		if reservation == null:
			return {"activated": false, "errors": ["决议引用未知预留%d。" % reservation_runtime_id]}
		if reservation.reservation_kind == &"management_time" and reservation.status == &"active":
			_end_reservation(reservation, &"consumed", world_state.absolute_sim_tick, &"management_time_spent")
		elif reservation.status == &"proposed":
			reservation.status = &"active"
			reservation.activated_sim_tick = world_state.absolute_sim_tick
			reservation.last_result_code = &"decision_activated"
			reservation.revision += 1
	return {"activated": true, "errors": [] as Array[String]}


func cancel_decision(world_state: WorldState, decision_runtime_id: int, reason_code: StringName = &"cancelled_by_authority") -> Array[String]:
	var decision: Variant = world_state.organizations.get_decision(decision_runtime_id)
	if decision == null or not decision.is_open():
		return ["只能取消开放决议。"]
	decision.status = &"cancelled"
	decision.closed_sim_tick = world_state.absolute_sim_tick
	decision.last_result_code = reason_code
	decision.revision += 1
	_release_blocking_reservations(world_state, decision, reason_code)
	var actor: Variant = world_state.characters.get_character(decision.approver_character_runtime_id)
	if actor != null and actor.decision_state.foreground_job_runtime_id == decision.management_job_runtime_id:
		for job: Variant in actor.decision_state.jobs:
			if job.runtime_id == decision.management_job_runtime_id and job.status == &"running":
				job.status = &"cancelled"
				job.result_code = reason_code
				job.revision += 1
		actor.decision_state.foreground_job_runtime_id = 0
	return []


func fulfill_decision(world_state: WorldState, decision_runtime_id: int) -> Array[String]:
	var decision: Variant = world_state.organizations.get_decision(decision_runtime_id)
	if decision == null or decision.status != &"active":
		return ["只能履行活动决议。"]
	var organization: Variant = world_state.organizations.get_organization(decision.organization_runtime_id)
	for reservation_runtime_id: int in decision.reservation_runtime_ids:
		var reservation: Variant = world_state.organizations.get_reservation(reservation_runtime_id)
		if reservation.status != &"active":
			continue
		if reservation.reservation_kind == &"budget_amount":
			organization.resources["management_budget_units"] = int(organization.resources.get("management_budget_units", 0)) - reservation.amount
		elif reservation.reservation_kind == &"rice_amount":
			# 批次3 / 3D：扩地建设费是固定成本，不可部分支付——池不足则履行失败（不扣款、预留保留）。
			# 前置防线在任务履行（claim 前足额校验），此处为双保险，同一 tick 内二者不矛盾。
			var rice := int(organization.resources.get("immortal_rice_units", 0))
			if rice < int(reservation.amount):
				return ["宗门%d扩地仙稻池不足（需%d实有%d），扩地决议履行失败。" % [organization.runtime_id, int(reservation.amount), rice]]
			organization.resources["immortal_rice_units"] = rice - int(reservation.amount)
		_end_reservation(reservation, &"consumed", world_state.absolute_sim_tick, &"decision_fulfilled")
	decision.status = &"fulfilled"
	decision.closed_sim_tick = world_state.absolute_sim_tick
	decision.last_result_code = &"decision_fulfilled"
	decision.revision += 1
	return []


func close_decision(world_state: WorldState, decision_runtime_id: int) -> Array[String]:
	var decision: Variant = world_state.organizations.get_decision(decision_runtime_id)
	if decision == null or decision.status not in [&"fulfilled", &"failed", &"cancelled", &"rejected"]:
		return ["只能关闭已终结决议。"]
	decision.status = &"closed"
	decision.closed_sim_tick = world_state.absolute_sim_tick
	decision.revision += 1
	return []


func expire_due_reservations(world_state: WorldState, organization: Variant) -> void:
	var affected_decisions: Dictionary = {}
	for reservation: RefCounted in organization.reservations:
		if reservation.is_blocking() and world_state.absolute_sim_tick >= reservation.period_end_sim_tick:
			_end_reservation(reservation, &"expired", world_state.absolute_sim_tick, &"reservation_deadline_reached")
			affected_decisions[reservation.decision_runtime_id] = true
	for raw_decision_id: Variant in affected_decisions.keys():
		var decision: Variant = world_state.organizations.get_decision(int(raw_decision_id))
		if decision != null and decision.is_open():
			decision.status = &"failed"
			decision.closed_sim_tick = world_state.absolute_sim_tick
			decision.last_result_code = &"reservation_expired"
			decision.revision += 1
			_release_blocking_reservations(world_state, decision, &"linked_reservation_expired")


func _make_reservation(world_state: WorldState, decision: Variant, kind: StringName, key: String, subject_kind: StringName, subject_runtime_id: int, amount: int, exclusive: bool, status: StringName) -> RefCounted:
	var reservation := RESERVATION_SCRIPT.new()
	reservation.runtime_id = world_state.allocate_runtime_id()
	reservation.organization_runtime_id = decision.organization_runtime_id
	reservation.decision_runtime_id = decision.runtime_id
	reservation.reservation_kind = kind
	reservation.reservation_key = key
	reservation.subject_kind = subject_kind
	reservation.subject_runtime_id = subject_runtime_id
	reservation.amount = amount
	reservation.exclusive = exclusive
	reservation.period_start_sim_tick = world_state.absolute_sim_tick
	reservation.period_end_sim_tick = decision.deadline_sim_tick
	reservation.status = status
	reservation.created_sim_tick = world_state.absolute_sim_tick
	reservation.activated_sim_tick = world_state.absolute_sim_tick if status == &"active" else -1
	return reservation


func _find_authorized_appointment(world_state: WorldState, organization: Variant, preferred_character_runtime_id: int, required_permissions: Array[StringName]) -> Dictionary:
	var appointments: Array = organization.position_appointments.duplicate()
	appointments.sort_custom(func(left: RefCounted, right: RefCounted) -> bool: return left.runtime_id < right.runtime_id)
	for appointment: RefCounted in appointments:
		if appointment.status != &"active":
			continue
		var character: Variant = world_state.characters.get_character(appointment.holder_character_runtime_id)
		if character == null or character.life_state != &"alive" or character.organization_runtime_id != organization.runtime_id:
			continue
		if preferred_character_runtime_id > 0 and character.runtime_id != preferred_character_runtime_id:
			continue
		var allowed := true
		for permission_id: StringName in required_permissions:
			if not _authority.get_permission_ids(appointment.position_definition_id).has(permission_id):
				allowed = false
				break
		if allowed:
			return {"appointment_runtime_id": appointment.runtime_id, "character_runtime_id": character.runtime_id}
	return {}


func _select_available_member(world_state: WorldState, organization: Variant, excluded_character_runtime_id: int) -> int:
	var member_ids: Array[int] = organization.member_character_runtime_ids.duplicate()
	member_ids.sort()
	for character_runtime_id: int in member_ids:
		if character_runtime_id == excluded_character_runtime_id:
			continue
		var character: Variant = world_state.characters.get_character(character_runtime_id)
		if character != null and character.life_state == &"alive" and not _has_blocking_reservation_key(organization, "character_slot:%d" % character_runtime_id):
			return character_runtime_id
	return 0


func _available_budget(organization: Variant) -> int:
	var reserved := 0
	for reservation: RefCounted in organization.reservations:
		if reservation.reservation_kind == &"budget_amount" and reservation.is_blocking():
			reserved += reservation.amount
	return int(organization.resources.get("management_budget_units", 0)) - reserved


func _has_blocking_reservation_key(organization: Variant, key: String) -> bool:
	for reservation: RefCounted in organization.reservations:
		if reservation.is_blocking() and reservation.reservation_key == key:
			return true
	return false


func _open_decision_for_issue(organization: Variant, issue_runtime_id: int) -> Variant:
	for decision: RefCounted in organization.decisions:
		if decision.source_issue_runtime_id == issue_runtime_id and decision.is_open():
			return decision
	return null


func _release_blocking_reservations(world_state: WorldState, decision: Variant, reason_code: StringName) -> void:
	for reservation_runtime_id: int in decision.reservation_runtime_ids:
		var reservation: Variant = world_state.organizations.get_reservation(reservation_runtime_id)
		if reservation != null and reservation.is_blocking():
			_end_reservation(reservation, &"released", world_state.absolute_sim_tick, reason_code)


func _end_reservation(reservation: Variant, status: StringName, sim_tick: int, result_code: StringName) -> void:
	reservation.status = status
	reservation.ended_sim_tick = sim_tick
	reservation.last_result_code = result_code
	reservation.revision += 1


func _rejected(reason: String) -> Dictionary:
	return {"created": false, "decision_runtime_id": 0, "errors": [] as Array[String], "rejection_reasons": [reason]}


func _register_definition(row: Dictionary) -> void:
	var candidate_id := StringName(String(row.get("candidate_id", "")))
	if candidate_id.is_empty() or _definitions.has(candidate_id):
		_errors.append("宗门决议候选ID为空或重复：%s。" % candidate_id)
		return
	var permissions: Array[StringName] = []
	var permission_strings := String(row.get("required_permission_ids", "")).split("|", false)
	var sorted_permissions := permission_strings.duplicate()
	sorted_permissions.sort()
	if permission_strings != sorted_permissions:
		_errors.append("宗门决议候选%s权限必须稳定排序。" % candidate_id)
	for raw_permission: String in permission_strings:
		var permission_id := StringName(raw_permission)
		if not AUTHORITY_SCRIPT.ALLOWED_PERMISSION_IDS.has(permission_id) or permissions.has(permission_id):
			_errors.append("宗门决议候选%s包含未知或重复权限%s。" % [candidate_id, permission_id])
		else:
			permissions.append(permission_id)
	if int(row.get("budget_amount", -1)) < 0 or int(row.get("management_workload_days", 0)) <= 0 or int(row.get("reservation_duration_days", 0)) <= 0:
		_errors.append("宗门决议候选%s的预算、管理工期或预留期限非法。" % candidate_id)
	_definitions[candidate_id] = {
		"budget_amount": int(row.get("budget_amount", 0)),
		"candidate_id": candidate_id,
		"decision_type": StringName(String(row.get("decision_type", ""))),
		"display_name": String(row.get("display_name", "")),
		"management_workload_days": int(row.get("management_workload_days", 0)),
		"required_permission_ids": permissions,
		"reservation_duration_days": int(row.get("reservation_duration_days", 0)),
		"sort_order": int(row.get("sort_order", 0)),
	}
