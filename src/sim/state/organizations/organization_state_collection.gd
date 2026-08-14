class_name OrganizationStateCollection
extends RefCounted

var _by_runtime_id: Dictionary = {}
var _runtime_id_by_definition_id: Dictionary = {}
var _organization_runtime_id_by_territory_cell: Dictionary = {}
var _organization_runtime_id_by_appointment: Dictionary = {}
var _organization_runtime_id_by_report: Dictionary = {}
var _organization_runtime_id_by_issue: Dictionary = {}
var _organization_runtime_id_by_decision: Dictionary = {}
var _organization_runtime_id_by_reservation: Dictionary = {}
var _organization_runtime_id_by_task: Dictionary = {}
var _organization_runtime_id_by_task_slot: Dictionary = {}
var _organization_runtime_id_by_shop_listing: Dictionary = {}
var _appointment_runtime_ids_by_character: Dictionary = {}


func add(organization: Variant) -> bool:
	if organization == null or organization.runtime_id <= 0 or organization.definition_id.is_empty():
		return false
	if organization.base_location_runtime_id <= 0 or organization.manager_character_runtime_id <= 0:
		return false
	if _by_runtime_id.has(organization.runtime_id) or _runtime_id_by_definition_id.has(organization.definition_id):
		return false
	var seen_cells: Dictionary = {}
	for cell_runtime_id: int in organization.territory_cell_runtime_ids:
		if cell_runtime_id <= 0 or seen_cells.has(cell_runtime_id) or _organization_runtime_id_by_territory_cell.has(cell_runtime_id):
			return false
		seen_cells[cell_runtime_id] = true
	var seen_nested_ids: Dictionary = {}
	for appointment: Variant in organization.position_appointments:
		if not appointment.validate("宗门%d" % organization.runtime_id).is_empty():
			return false
		if appointment.organization_runtime_id != organization.runtime_id or _nested_runtime_id_in_use(appointment.runtime_id) or seen_nested_ids.has(appointment.runtime_id):
			return false
		seen_nested_ids[appointment.runtime_id] = true
	for report: Variant in organization.reports:
		if not report.validate("宗门%d" % organization.runtime_id).is_empty():
			return false
		if report.organization_runtime_id != organization.runtime_id or _nested_runtime_id_in_use(report.runtime_id) or seen_nested_ids.has(report.runtime_id):
			return false
		seen_nested_ids[report.runtime_id] = true
	for issue: Variant in organization.issues:
		if not issue.validate("宗门%d" % organization.runtime_id).is_empty():
			return false
		if issue.organization_runtime_id != organization.runtime_id or _nested_runtime_id_in_use(issue.runtime_id) or seen_nested_ids.has(issue.runtime_id):
			return false
		seen_nested_ids[issue.runtime_id] = true
	for decision: Variant in organization.decisions:
		if not decision.validate("宗门%d" % organization.runtime_id).is_empty():
			return false
		if decision.organization_runtime_id != organization.runtime_id or _nested_runtime_id_in_use(decision.runtime_id) or seen_nested_ids.has(decision.runtime_id):
			return false
		seen_nested_ids[decision.runtime_id] = true
	for reservation: Variant in organization.reservations:
		if not reservation.validate("宗门%d" % organization.runtime_id).is_empty():
			return false
		if reservation.organization_runtime_id != organization.runtime_id or _nested_runtime_id_in_use(reservation.runtime_id) or seen_nested_ids.has(reservation.runtime_id):
			return false
		seen_nested_ids[reservation.runtime_id] = true
	for task: Variant in organization.tasks:
		if not task.validate("宗门%d" % organization.runtime_id).is_empty():
			return false
		if task.organization_runtime_id != organization.runtime_id or _nested_runtime_id_in_use(task.runtime_id) or seen_nested_ids.has(task.runtime_id):
			return false
		seen_nested_ids[task.runtime_id] = true
	for slot: Variant in organization.task_participant_slots:
		if not slot.validate("宗门%d" % organization.runtime_id).is_empty():
			return false
		if slot.organization_runtime_id != organization.runtime_id or _nested_runtime_id_in_use(slot.runtime_id) or seen_nested_ids.has(slot.runtime_id):
			return false
		seen_nested_ids[slot.runtime_id] = true
	for listing: Variant in organization.shop_listings:
		if not listing.validate("宗门%d" % organization.runtime_id).is_empty():
			return false
		if listing.organization_runtime_id != organization.runtime_id or _nested_runtime_id_in_use(listing.runtime_id) or seen_nested_ids.has(listing.runtime_id):
			return false
		seen_nested_ids[listing.runtime_id] = true
	_by_runtime_id[organization.runtime_id] = organization
	_runtime_id_by_definition_id[organization.definition_id] = organization.runtime_id
	for cell_runtime_id: int in organization.territory_cell_runtime_ids:
		_organization_runtime_id_by_territory_cell[cell_runtime_id] = organization.runtime_id
	_index_nested_states(organization)
	return true


func get_organization(runtime_id: int) -> Variant:
	return _by_runtime_id.get(runtime_id)


func get_organization_by_definition_id(definition_id: StringName) -> Variant:
	return get_organization(int(_runtime_id_by_definition_id.get(definition_id, 0)))


func get_count() -> int:
	return _by_runtime_id.size()


func get_runtime_ids() -> Array[int]:
	var result: Array[int] = []
	for raw_id: Variant in _by_runtime_id.keys():
		result.append(int(raw_id))
	result.sort()
	return result


func get_appointment_count() -> int:
	return _organization_runtime_id_by_appointment.size()


func get_report_count() -> int:
	return _organization_runtime_id_by_report.size()


func get_issue_count() -> int:
	return _organization_runtime_id_by_issue.size()


func get_decision_count() -> int:
	return _organization_runtime_id_by_decision.size()


func get_reservation_count() -> int:
	return _organization_runtime_id_by_reservation.size()


func get_task_count() -> int:
	return _organization_runtime_id_by_task.size()


func get_task_slot_count() -> int:
	return _organization_runtime_id_by_task_slot.size()


func has_organization(runtime_id: int) -> bool:
	return _by_runtime_id.has(runtime_id)


func get_owner_runtime_id(cell_runtime_id: int) -> int:
	return int(_organization_runtime_id_by_territory_cell.get(cell_runtime_id, 0))


func claim_unowned_cell(organization_runtime_id: int, cell: Variant, changed_sim_tick: int, source_event_id: int = 0) -> bool:
	var organization: Variant = get_organization(organization_runtime_id)
	if organization == null or cell == null or cell.owner_organization_runtime_id > 0:
		return false
	if _organization_runtime_id_by_territory_cell.has(cell.runtime_id) or organization.territory_cell_runtime_ids.has(cell.runtime_id):
		return false
	cell.owner_organization_runtime_id = organization_runtime_id
	cell.ownership_changed_sim_tick = changed_sim_tick
	cell.ownership_source_event_id = source_event_id
	organization.territory_cell_runtime_ids.append(cell.runtime_id)
	organization.territory_cell_runtime_ids.sort()
	_organization_runtime_id_by_territory_cell[cell.runtime_id] = organization_runtime_id
	return true


func get_appointment(runtime_id: int) -> Variant:
	var organization: Variant = get_organization(int(_organization_runtime_id_by_appointment.get(runtime_id, 0)))
	if organization == null:
		return null
	for appointment: Variant in organization.position_appointments:
		if appointment.runtime_id == runtime_id:
			return appointment
	return null


# 宗门覆灭/领地转让时释放全部领地（同步清理格子归属与集合索引），返回被释放的格子。
# 整块规则下不再存在"按比例释放领地"的 API——领地只能整块认领或整块因战败/覆灭而失去。
func release_all_territory(organization_runtime_id: int, map_state: Variant, changed_sim_tick: int, source_event_id: int = 0) -> Array[int]:
	var released: Array[int] = []
	var organization: Variant = get_organization(organization_runtime_id)
	if organization == null:
		return released
	for cell_runtime_id: int in organization.territory_cell_runtime_ids.duplicate():
		if int(_organization_runtime_id_by_territory_cell.get(cell_runtime_id, 0)) == organization_runtime_id:
			_organization_runtime_id_by_territory_cell.erase(cell_runtime_id)
		if map_state != null:
			var cell: Variant = map_state.get_cell(cell_runtime_id)
			if cell != null and cell.owner_organization_runtime_id == organization_runtime_id:
				cell.owner_organization_runtime_id = 0
				cell.ownership_changed_sim_tick = changed_sim_tick
				cell.ownership_source_event_id = source_event_id
		released.append(cell_runtime_id)
	organization.territory_cell_runtime_ids.clear()
	released.sort()
	return released


# #94：继任需要为新宗主登记任职（此前任职只在开局场景注入，无运行期入口）。
func add_appointment(organization_runtime_id: int, appointment: Variant) -> bool:
	var organization: Variant = get_organization(organization_runtime_id)
	if organization == null or appointment == null or appointment.organization_runtime_id != organization_runtime_id:
		return false
	if not appointment.validate("宗门%d" % organization_runtime_id).is_empty() or _nested_runtime_id_in_use(appointment.runtime_id):
		return false
	organization.position_appointments.append(appointment)
	_organization_runtime_id_by_appointment[appointment.runtime_id] = organization_runtime_id
	if not _appointment_runtime_ids_by_character.has(appointment.holder_character_runtime_id):
		_appointment_runtime_ids_by_character[appointment.holder_character_runtime_id] = [] as Array[int]
	(_appointment_runtime_ids_by_character[appointment.holder_character_runtime_id] as Array[int]).append(appointment.runtime_id)
	(_appointment_runtime_ids_by_character[appointment.holder_character_runtime_id] as Array[int]).sort()
	return true


func get_report(runtime_id: int) -> Variant:
	var organization: Variant = get_organization(int(_organization_runtime_id_by_report.get(runtime_id, 0)))
	if organization == null:
		return null
	for report: Variant in organization.reports:
		if report.runtime_id == runtime_id:
			return report
	return null


func add_report(organization_runtime_id: int, report: Variant) -> bool:
	var organization: Variant = get_organization(organization_runtime_id)
	if organization == null or report == null or report.organization_runtime_id != organization_runtime_id:
		return false
	if not report.validate("宗门%d" % organization_runtime_id).is_empty() or _nested_runtime_id_in_use(report.runtime_id):
		return false
	organization.reports.append(report)
	_organization_runtime_id_by_report[report.runtime_id] = organization_runtime_id
	return true


func get_issue(runtime_id: int) -> Variant:
	var organization: Variant = get_organization(int(_organization_runtime_id_by_issue.get(runtime_id, 0)))
	if organization == null:
		return null
	for issue: Variant in organization.issues:
		if issue.runtime_id == runtime_id:
			return issue
	return null


func add_issue(organization_runtime_id: int, issue: Variant) -> bool:
	var organization: Variant = get_organization(organization_runtime_id)
	if organization == null or issue == null or issue.organization_runtime_id != organization_runtime_id:
		return false
	if not issue.validate("宗门%d" % organization_runtime_id).is_empty() or _nested_runtime_id_in_use(issue.runtime_id):
		return false
	for existing: Variant in organization.issues:
		if existing.merge_key == issue.merge_key and existing.is_active():
			return false
	organization.issues.append(issue)
	_organization_runtime_id_by_issue[issue.runtime_id] = organization_runtime_id
	return true


func get_decision(runtime_id: int) -> Variant:
	var organization: Variant = get_organization(int(_organization_runtime_id_by_decision.get(runtime_id, 0)))
	if organization == null:
		return null
	for decision: Variant in organization.decisions:
		if decision.runtime_id == runtime_id:
			return decision
	return null


func get_reservation(runtime_id: int) -> Variant:
	var organization: Variant = get_organization(int(_organization_runtime_id_by_reservation.get(runtime_id, 0)))
	if organization == null:
		return null
	for reservation: Variant in organization.reservations:
		if reservation.runtime_id == runtime_id:
			return reservation
	return null


func add_decision(organization_runtime_id: int, decision: Variant) -> bool:
	var organization: Variant = get_organization(organization_runtime_id)
	if organization == null or decision == null or decision.organization_runtime_id != organization_runtime_id:
		return false
	if not decision.validate("宗门%d" % organization_runtime_id).is_empty() or _nested_runtime_id_in_use(decision.runtime_id):
		return false
	for existing: Variant in organization.decisions:
		if existing.source_issue_runtime_id == decision.source_issue_runtime_id and existing.is_open():
			return false
	organization.decisions.append(decision)
	_organization_runtime_id_by_decision[decision.runtime_id] = organization_runtime_id
	return true


func add_reservation(organization_runtime_id: int, reservation: Variant) -> bool:
	var organization: Variant = get_organization(organization_runtime_id)
	if organization == null or reservation == null or reservation.organization_runtime_id != organization_runtime_id:
		return false
	if not reservation.validate("宗门%d" % organization_runtime_id).is_empty() or _nested_runtime_id_in_use(reservation.runtime_id):
		return false
	if reservation.is_blocking():
		for existing: Variant in organization.reservations:
			if existing.is_blocking() and existing.reservation_key == reservation.reservation_key:
				return false
	organization.reservations.append(reservation)
	_organization_runtime_id_by_reservation[reservation.runtime_id] = organization_runtime_id
	return true


func get_task(runtime_id: int) -> Variant:
	var organization: Variant = get_organization(int(_organization_runtime_id_by_task.get(runtime_id, 0)))
	if organization == null:
		return null
	for task: Variant in organization.tasks:
		if task.runtime_id == runtime_id:
			return task
	return null


func get_task_slot(runtime_id: int) -> Variant:
	var organization: Variant = get_organization(int(_organization_runtime_id_by_task_slot.get(runtime_id, 0)))
	if organization == null:
		return null
	for slot: Variant in organization.task_participant_slots:
		if slot.runtime_id == runtime_id:
			return slot
	return null


func add_task(organization_runtime_id: int, task: Variant) -> bool:
	var organization: Variant = get_organization(organization_runtime_id)
	if organization == null or task == null or task.organization_runtime_id != organization_runtime_id:
		return false
	if not task.validate("宗门%d" % organization_runtime_id).is_empty() or _nested_runtime_id_in_use(task.runtime_id):
		return false
	# 战争任务（war_attack/war_defend）无来源决议且宗门可同时进行多场战争，不做同决议去重。
	var is_war_task: bool = task.task_type == &"war_attack" or task.task_type == &"war_defend"
	if not is_war_task:
		for existing: Variant in organization.tasks:
			if existing.source_decision_runtime_id == task.source_decision_runtime_id and existing.is_open():
				return false
	organization.tasks.append(task)
	_organization_runtime_id_by_task[task.runtime_id] = organization_runtime_id
	return true


func add_task_slot(organization_runtime_id: int, slot: Variant) -> bool:
	var organization: Variant = get_organization(organization_runtime_id)
	if organization == null or slot == null or slot.organization_runtime_id != organization_runtime_id:
		return false
	if not slot.validate("宗门%d" % organization_runtime_id).is_empty() or _nested_runtime_id_in_use(slot.runtime_id):
		return false
	if get_task(slot.task_runtime_id) == null:
		return false
	organization.task_participant_slots.append(slot)
	_organization_runtime_id_by_task_slot[slot.runtime_id] = organization_runtime_id
	return true


func get_shop_listing(runtime_id: int) -> Variant:
	var organization: Variant = get_organization(int(_organization_runtime_id_by_shop_listing.get(runtime_id, 0)))
	if organization == null:
		return null
	for listing: Variant in organization.shop_listings:
		if listing.runtime_id == runtime_id:
			return listing
	return null


func add_shop_listing(organization_runtime_id: int, listing: Variant) -> bool:
	var organization: Variant = get_organization(organization_runtime_id)
	if organization == null or listing == null or listing.organization_runtime_id != organization_runtime_id:
		return false
	if not listing.validate("宗门%d" % organization_runtime_id).is_empty() or _nested_runtime_id_in_use(listing.runtime_id):
		return false
	organization.shop_listings.append(listing)
	_organization_runtime_id_by_shop_listing[listing.runtime_id] = organization_runtime_id
	return true


func get_active_appointment_runtime_ids_for_character(character_runtime_id: int) -> Array[int]:
	var result: Array[int] = []
	for raw_id: Variant in _appointment_runtime_ids_by_character.get(character_runtime_id, []):
		var appointment: Variant = get_appointment(int(raw_id))
		if appointment != null and appointment.status == &"active":
			result.append(appointment.runtime_id)
	result.sort()
	return result


func validate_references(map_state: Variant, characters: Variant, items: Variant = null, event_store: Variant = null) -> Array[String]:
	var errors: Array[String] = []
	for organization: Variant in _by_runtime_id.values():
		if not OrganizationState.ALLOWED_LIFECYCLE_STATUSES.has(organization.lifecycle_status):
			errors.append("宗门%d生命周期状态非法：%s。" % [organization.runtime_id, organization.lifecycle_status])
		if not map_state.has_location(organization.base_location_runtime_id):
			errors.append("宗门%d引用了不存在的驻地%d。" % [organization.runtime_id, organization.base_location_runtime_id])
		if not characters.has_character(organization.manager_character_runtime_id):
			errors.append("宗门%d引用了不存在的管理者%d。" % [organization.runtime_id, organization.manager_character_runtime_id])
		# #94：已覆灭宗门是历史墓碑——成员/领地/任职已释放，不再受在营宗门的归属不变量约束。
		if organization.is_dissolved():
			if not organization.territory_cell_runtime_ids.is_empty():
				errors.append("宗门%d已覆灭但仍持有领地。" % organization.runtime_id)
			if not organization.member_character_runtime_ids.is_empty():
				errors.append("宗门%d已覆灭但仍持有成员。" % organization.runtime_id)
			if organization.dissolved_sim_tick <= 0 or organization.dissolve_reason_code.is_empty():
				errors.append("宗门%d已覆灭但缺少覆灭时刻或原因。" % organization.runtime_id)
			continue
		for cell_runtime_id: int in organization.territory_cell_runtime_ids:
			if not map_state.has_cell(cell_runtime_id):
				errors.append("宗门%d领地格子%d不存在。" % [organization.runtime_id, cell_runtime_id])
		for character_runtime_id: int in organization.member_character_runtime_ids:
			var character: Variant = characters.get_character(character_runtime_id)
			if character == null:
				errors.append("宗门%d成员%d不存在。" % [organization.runtime_id, character_runtime_id])
			elif character.organization_runtime_id != organization.runtime_id:
				errors.append("宗门%d与人物%d的归属关系不一致。" % [organization.runtime_id, character_runtime_id])
		var active_leader_count := 0
		for appointment: Variant in organization.position_appointments:
			errors.append_array(appointment.validate("宗门%d" % organization.runtime_id))
			var holder: Variant = characters.get_character(appointment.holder_character_runtime_id)
			if holder == null or holder.organization_runtime_id != organization.runtime_id:
				errors.append("宗门%d任职%d的持职人物不属于本宗门。" % [organization.runtime_id, appointment.runtime_id])
			elif appointment.status == &"active" and holder.life_state != &"alive":
				errors.append("宗门%d活动任职%d的持职人物已非存活状态。" % [organization.runtime_id, appointment.runtime_id])
			if appointment.position_definition_id == &"position_sect_leader" and appointment.status == &"active":
				active_leader_count += 1
				if appointment.holder_character_runtime_id != organization.manager_character_runtime_id:
					errors.append("宗门%d活动宗主任职与管理者兼容索引不一致。" % organization.runtime_id)
		var indexed_manager: Variant = characters.get_character(organization.manager_character_runtime_id)
		var expected_active_leader_count := 1 if indexed_manager != null and indexed_manager.life_state == &"alive" else 0
		if active_leader_count != expected_active_leader_count:
			errors.append("宗门%d的活动宗主任职数必须与管理者生命状态一致。" % organization.runtime_id)
		for report: Variant in organization.reports:
			errors.append_array(report.validate("宗门%d" % organization.runtime_id))
			var recipient: Variant = get_appointment(report.recipient_appointment_runtime_id)
			if recipient == null or recipient.organization_runtime_id != organization.runtime_id:
				errors.append("宗门%d报告%d的接收任职无效。" % [organization.runtime_id, report.runtime_id])
			if not characters.has_character(report.reporter_character_runtime_id):
				errors.append("宗门%d报告%d的报告人不存在。" % [organization.runtime_id, report.runtime_id])
			if report.subject_kind == &"organization" and not has_organization(report.subject_runtime_id):
				errors.append("宗门%d报告%d引用未知宗门主题。" % [organization.runtime_id, report.runtime_id])
			elif report.subject_kind == &"character" and not characters.has_character(report.subject_runtime_id):
				errors.append("宗门%d报告%d引用未知人物主题。" % [organization.runtime_id, report.runtime_id])
			elif report.subject_kind == &"location" and not map_state.has_location(report.subject_runtime_id):
				errors.append("宗门%d报告%d引用未知地点主题。" % [organization.runtime_id, report.runtime_id])
			elif report.subject_kind == &"item" and (items == null or not items.has_item(report.subject_runtime_id)):
				errors.append("宗门%d报告%d引用未知物品主题。" % [organization.runtime_id, report.runtime_id])
			if event_store != null:
				for event_id: int in report.evidence_event_ids:
					if not event_store.has_event(event_id):
						errors.append("宗门%d报告%d引用未知证据事件%d。" % [organization.runtime_id, report.runtime_id, event_id])
		for issue: Variant in organization.issues:
			errors.append_array(issue.validate("宗门%d" % organization.runtime_id))
			if issue.organization_runtime_id != organization.runtime_id:
				errors.append("宗门%d议题%d的所属宗门不一致。" % [organization.runtime_id, issue.runtime_id])
			if issue.subject_kind == &"item" and (items == null or not items.has_item(issue.subject_runtime_id)):
				errors.append("宗门%d议题%d引用未知物品主题。" % [organization.runtime_id, issue.runtime_id])
			for report_runtime_id: int in issue.source_report_runtime_ids:
				var source_report: Variant = get_report(report_runtime_id)
				if source_report == null or source_report.organization_runtime_id != organization.runtime_id:
					errors.append("宗门%d议题%d引用未知来源报告%d。" % [organization.runtime_id, issue.runtime_id, report_runtime_id])
		var blocking_reservation_keys: Dictionary = {}
		for reservation: Variant in organization.reservations:
			errors.append_array(reservation.validate("宗门%d" % organization.runtime_id))
			if get_decision(reservation.decision_runtime_id) == null:
				errors.append("宗门%d预留%d引用未知决议。" % [organization.runtime_id, reservation.runtime_id])
			if reservation.subject_kind == &"character" and not characters.has_character(reservation.subject_runtime_id):
				errors.append("宗门%d预留%d引用未知人物。" % [organization.runtime_id, reservation.runtime_id])
			elif reservation.subject_kind == &"item" and (items == null or not items.has_item(reservation.subject_runtime_id)):
				errors.append("宗门%d预留%d引用未知物品。" % [organization.runtime_id, reservation.runtime_id])
			elif reservation.subject_kind == &"organization" and reservation.subject_runtime_id != organization.runtime_id:
				errors.append("宗门%d预留%d引用其他宗门。" % [organization.runtime_id, reservation.runtime_id])
			if reservation.is_blocking():
				if blocking_reservation_keys.has(reservation.reservation_key):
					errors.append("宗门%d存在重复阻塞预留键%s。" % [organization.runtime_id, reservation.reservation_key])
				blocking_reservation_keys[reservation.reservation_key] = true
		for decision: Variant in organization.decisions:
			errors.append_array(decision.validate("宗门%d" % organization.runtime_id))
			var source_issue: Variant = get_issue(decision.source_issue_runtime_id)
			if source_issue == null or source_issue.organization_runtime_id != organization.runtime_id:
				errors.append("宗门%d决议%d引用未知来源议题。" % [organization.runtime_id, decision.runtime_id])
			var proposer: Variant = characters.get_character(decision.proposer_character_runtime_id)
			var approver: Variant = characters.get_character(decision.approver_character_runtime_id)
			if proposer == null or proposer.organization_runtime_id != organization.runtime_id or approver == null or approver.organization_runtime_id != organization.runtime_id:
				errors.append("宗门%d决议%d的提出者或批准者无效。" % [organization.runtime_id, decision.runtime_id])
			for reservation_runtime_id: int in decision.reservation_runtime_ids:
				var reservation: Variant = get_reservation(reservation_runtime_id)
				if reservation == null or reservation.decision_runtime_id != decision.runtime_id:
					errors.append("宗门%d决议%d引用未知预留%d。" % [organization.runtime_id, decision.runtime_id, reservation_runtime_id])
		for task: Variant in organization.tasks:
			errors.append_array(task.validate("宗门%d" % organization.runtime_id))
			var source_decision: Variant = get_decision(task.source_decision_runtime_id)
			if source_decision == null or source_decision.organization_runtime_id != organization.runtime_id:
				errors.append("宗门%d任务%d引用未知来源决议。" % [organization.runtime_id, task.runtime_id])
			if task.parent_task_runtime_id > 0:
				var parent_task: Variant = get_task(task.parent_task_runtime_id)
				if parent_task == null or parent_task.organization_runtime_id != organization.runtime_id:
					errors.append("宗门%d任务%d引用未知父任务。" % [organization.runtime_id, task.runtime_id])
			var publisher: Variant = characters.get_character(task.publisher_character_runtime_id)
			var publisher_appointment: Variant = get_appointment(task.publisher_appointment_runtime_id)
			if publisher == null or publisher.organization_runtime_id != organization.runtime_id or publisher_appointment == null or publisher_appointment.holder_character_runtime_id != task.publisher_character_runtime_id:
				errors.append("宗门%d任务%d的发布者或发布任职无效。" % [organization.runtime_id, task.runtime_id])
			if items == null or not items.has_item(task.target_item_runtime_id):
				errors.append("宗门%d任务%d引用未知目标物品。" % [organization.runtime_id, task.runtime_id])
			if not map_state.has_location(task.source_location_runtime_id) or not map_state.has_location(task.target_location_runtime_id):
				errors.append("宗门%d任务%d引用未知起止地点。" % [organization.runtime_id, task.runtime_id])
			for reservation_runtime_id: int in task.authorized_reservation_runtime_ids:
				var authorized_reservation: Variant = get_reservation(reservation_runtime_id)
				if authorized_reservation == null or authorized_reservation.decision_runtime_id != task.source_decision_runtime_id:
					errors.append("宗门%d任务%d引用无效授权预留%d。" % [organization.runtime_id, task.runtime_id, reservation_runtime_id])
			for slot_runtime_id: int in task.participant_slot_runtime_ids:
				var task_slot: Variant = get_task_slot(slot_runtime_id)
				if task_slot == null or task_slot.task_runtime_id != task.runtime_id:
					errors.append("宗门%d任务%d引用未知参与席位%d。" % [organization.runtime_id, task.runtime_id, slot_runtime_id])
		for task_slot: Variant in organization.task_participant_slots:
			errors.append_array(task_slot.validate("宗门%d" % organization.runtime_id))
			if get_task(task_slot.task_runtime_id) == null:
				errors.append("宗门%d任务席位%d引用未知任务。" % [organization.runtime_id, task_slot.runtime_id])
			for character_runtime_id: int in task_slot.eligible_character_runtime_ids:
				var eligible_character: Variant = characters.get_character(character_runtime_id)
				if eligible_character == null or eligible_character.organization_runtime_id != organization.runtime_id:
					errors.append("宗门%d任务席位%d引用非法候选人物%d。" % [organization.runtime_id, task_slot.runtime_id, character_runtime_id])
		var account_entry_by_id: Dictionary = {}
		for entry: Dictionary in organization.task_account_entries:
			var entry_id := int(entry.get("runtime_id", 0))
			if entry_id <= 0 or account_entry_by_id.has(entry_id):
				errors.append("宗门%d存在非法或重复的任务账目运行ID。" % organization.runtime_id)
			account_entry_by_id[entry_id] = entry
			if int(entry.get("organization_runtime_id", 0)) != organization.runtime_id:
				errors.append("宗门%d任务账目%d的宗门归属不一致。" % [organization.runtime_id, entry_id])
			if get_task(int(entry.get("task_runtime_id", 0))) == null or not characters.has_character(int(entry.get("character_runtime_id", 0))):
				errors.append("宗门%d任务账目%d引用未知任务或人物。" % [organization.runtime_id, entry_id])
			if StringName(entry.get("account_kind", "")) not in [&"merit_value", &"contribution_points"] or int(entry.get("amount", -1)) < 0:
				errors.append("宗门%d任务账目%d的账户类型或数额非法。" % [organization.runtime_id, entry_id])
		for task: Variant in organization.tasks:
			for account_entry_runtime_id: int in task.account_entry_runtime_ids:
				if not account_entry_by_id.has(account_entry_runtime_id) or int(account_entry_by_id[account_entry_runtime_id].get("task_runtime_id", 0)) != task.runtime_id:
					errors.append("宗门%d任务%d引用未知账目%d。" % [organization.runtime_id, task.runtime_id, account_entry_runtime_id])
			if task.status == &"closed":
				if task.outcome_evaluation.is_empty() or task.responsibility_evaluation.is_empty() or task.closed_sim_tick < 0:
					errors.append("宗门%d已关闭任务%d缺少结果、责任评价或关闭时刻。" % [organization.runtime_id, task.runtime_id])
	return errors


func to_canonical_array() -> Array[Dictionary]:
	var ids: Array[int] = []
	for raw_id: Variant in _by_runtime_id.keys():
		ids.append(int(raw_id))
	ids.sort()
	var result: Array[Dictionary] = []
	for runtime_id: int in ids:
		result.append(get_organization(runtime_id).to_canonical_dict())
	return result


func _nested_runtime_id_in_use(runtime_id: int) -> bool:
	return runtime_id <= 0 or _by_runtime_id.has(runtime_id) or _organization_runtime_id_by_appointment.has(runtime_id) or _organization_runtime_id_by_report.has(runtime_id) or _organization_runtime_id_by_issue.has(runtime_id) or _organization_runtime_id_by_decision.has(runtime_id) or _organization_runtime_id_by_reservation.has(runtime_id) or _organization_runtime_id_by_task.has(runtime_id) or _organization_runtime_id_by_task_slot.has(runtime_id)


func _index_nested_states(organization: Variant) -> void:
	for appointment: Variant in organization.position_appointments:
		_organization_runtime_id_by_appointment[appointment.runtime_id] = organization.runtime_id
		if not _appointment_runtime_ids_by_character.has(appointment.holder_character_runtime_id):
			_appointment_runtime_ids_by_character[appointment.holder_character_runtime_id] = [] as Array[int]
		(_appointment_runtime_ids_by_character[appointment.holder_character_runtime_id] as Array[int]).append(appointment.runtime_id)
		(_appointment_runtime_ids_by_character[appointment.holder_character_runtime_id] as Array[int]).sort()
	for report: Variant in organization.reports:
		_organization_runtime_id_by_report[report.runtime_id] = organization.runtime_id
	for issue: Variant in organization.issues:
		_organization_runtime_id_by_issue[issue.runtime_id] = organization.runtime_id
	for decision: Variant in organization.decisions:
		_organization_runtime_id_by_decision[decision.runtime_id] = organization.runtime_id
	for reservation: Variant in organization.reservations:
		_organization_runtime_id_by_reservation[reservation.runtime_id] = organization.runtime_id
	for task: Variant in organization.tasks:
		_organization_runtime_id_by_task[task.runtime_id] = organization.runtime_id
	for slot: Variant in organization.task_participant_slots:
		_organization_runtime_id_by_task_slot[slot.runtime_id] = organization.runtime_id
	for listing: Variant in organization.shop_listings:
		_organization_runtime_id_by_shop_listing[listing.runtime_id] = organization.runtime_id
