class_name OrganizationAuthorityService
extends RefCounted

const POSITION_FILE_ID: StringName = &"organization_position_definitions"
const ALLOWED_PERMISSION_IDS: Array[StringName] = [
	&"approve_budget", &"assign_members", &"close_tasks", &"evaluate_tasks",
	&"form_decisions", &"propose_issues", &"publish_tasks", &"reserve_items",
	&"view_domain_reports",
]

var _definitions: Dictionary = {}
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	if catalog == null:
		_errors.append("职位权限服务缺少配置目录。")
		return
	for row: Dictionary in catalog.get_csv_rows(POSITION_FILE_ID):
		_register_definition(row)


func get_errors() -> Array[String]:
	return _errors.duplicate()


func has_definition(position_definition_id: StringName) -> bool:
	return _definitions.has(position_definition_id)


func get_definition(position_definition_id: StringName) -> Dictionary:
	return Dictionary(_definitions.get(position_definition_id, {})).duplicate(true)


func get_permission_ids(position_definition_id: StringName) -> Array[StringName]:
	var result: Array[StringName] = []
	var definition: Dictionary = _definitions.get(position_definition_id, {})
	for raw_permission_id: Variant in definition.get("permission_ids", []):
		result.append(StringName(String(raw_permission_id)))
	return result


func has_permission(organization: Variant, character_runtime_id: int, permission_id: StringName) -> bool:
	if organization == null or character_runtime_id <= 0 or not ALLOWED_PERMISSION_IDS.has(permission_id):
		return false
	for appointment: Variant in organization.position_appointments:
		if appointment.status != &"active" or appointment.holder_character_runtime_id != character_runtime_id:
			continue
		if get_permission_ids(appointment.position_definition_id).has(permission_id):
			return true
	return false


func validate_organization_positions(organization: Variant) -> Array[String]:
	var errors: Array[String] = []
	if organization == null:
		return ["职位权限校验缺少宗门状态。"]
	var active_count_by_definition: Dictionary = {}
	for appointment: Variant in organization.position_appointments:
		var position_definition_id: StringName = appointment.position_definition_id
		if not has_definition(position_definition_id):
			errors.append("宗门%d任职%d引用未知职位%s。" % [organization.runtime_id, appointment.runtime_id, position_definition_id])
			continue
		if appointment.status == &"active":
			active_count_by_definition[position_definition_id] = int(active_count_by_definition.get(position_definition_id, 0)) + 1
	for raw_position_definition_id: Variant in active_count_by_definition.keys():
		var position_definition_id := StringName(String(raw_position_definition_id))
		var definition: Dictionary = _definitions[position_definition_id]
		var active_count := int(active_count_by_definition[position_definition_id])
		var seat_limit := int(definition["seat_limit"])
		if active_count > seat_limit:
			errors.append("宗门%d职位%s活动任职数%d超过席位上限%d。" % [organization.runtime_id, position_definition_id, active_count, seat_limit])
	return errors


func get_readable_reports(organization: Variant, character_runtime_id: int, current_sim_tick: int) -> Array[RefCounted]:
	var result: Array[RefCounted] = []
	if organization == null or current_sim_tick < 0:
		return result
	var readable_appointment_ids: Dictionary = {}
	for appointment: Variant in organization.position_appointments:
		if appointment.status == &"active" \
			and appointment.holder_character_runtime_id == character_runtime_id \
			and get_permission_ids(appointment.position_definition_id).has(&"view_domain_reports"):
			readable_appointment_ids[appointment.runtime_id] = true
	for report: Variant in organization.reports:
		if report.status != &"delivered" or report.delivered_sim_tick > current_sim_tick:
			continue
		if report.expires_sim_tick > 0 and current_sim_tick >= report.expires_sim_tick:
			continue
		if readable_appointment_ids.has(report.recipient_appointment_runtime_id):
			result.append(report)
	result.sort_custom(func(left: RefCounted, right: RefCounted) -> bool: return left.runtime_id < right.runtime_id)
	return result


func _register_definition(row: Dictionary) -> void:
	var position_id := StringName(String(row.get("position_id", "")))
	if position_id.is_empty() or _definitions.has(position_id):
		_errors.append("职位定义ID为空或重复：%s。" % position_id)
		return
	var permissions: Array[StringName] = []
	var permission_strings: Array[String] = []
	var seen: Dictionary = {}
	var raw_permissions := String(row.get("permission_ids", "")).split("|", false)
	for raw_permission_id: String in raw_permissions:
		var permission_id := StringName(raw_permission_id)
		if not DefinitionIdValidator.is_valid(raw_permission_id) or not ALLOWED_PERMISSION_IDS.has(permission_id):
			_errors.append("职位%s包含未知权限：%s。" % [position_id, permission_id])
			continue
		if seen.has(permission_id):
			_errors.append("职位%s包含重复权限：%s。" % [position_id, permission_id])
			continue
		seen[permission_id] = true
		permissions.append(permission_id)
		permission_strings.append(raw_permission_id)
	var sorted_permission_strings := permission_strings.duplicate()
	sorted_permission_strings.sort()
	if permission_strings != sorted_permission_strings:
		_errors.append("职位%s的权限必须按ID稳定排序。" % position_id)
	permissions.sort_custom(func(left: StringName, right: StringName) -> bool: return String(left) < String(right))
	if int(row.get("management_support", -1)) < 0 or int(row.get("seat_limit", 0)) <= 0:
		_errors.append("职位%s的管理支持或席位上限非法。" % position_id)
	_definitions[position_id] = {
		"allows_delegation": bool(row.get("allows_delegation", false)),
		"display_name": String(row.get("display_name", "")),
		"management_support": int(row.get("management_support", 0)),
		"permission_ids": permissions,
		"position_id": position_id,
		"seat_limit": int(row.get("seat_limit", 0)),
		"sort_order": int(row.get("sort_order", 0)),
	}
