extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const AUTHORITY_SCRIPT := preload("res://src/sim/organizations/organization_authority_service.gd")
const SAVE_SERVICE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")
const ORGANIZATION_SCRIPT := preload("res://src/sim/state/organizations/organization_state.gd")
const APPOINTMENT_SCRIPT := preload("res://src/sim/state/organizations/organization_position_appointment_state.gd")
const REPORT_SCRIPT := preload("res://src/sim/state/organizations/organization_report_state.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_default_authority_and_finite_reports(failures)
	_test_invalid_permission_configuration(failures)
	_test_permission_is_scoped_to_recipient_appointment(failures)
	_test_seat_limit_validation(failures)
	_test_nested_canonical_order(failures)
	_test_save_restore_rebuilds_indexes(failures)
	return failures


func _test_default_authority_and_finite_reports(failures: Array[String]) -> void:
	var context := _new_world_context(failures)
	if context.is_empty():
		return
	var world: WorldState = context["world"]
	var catalog: ConfigCatalog = context["catalog"]
	var authority: RefCounted = AUTHORITY_SCRIPT.new(catalog)
	_expect_true(failures, authority.get_errors().is_empty(), "默认职位权限定义应通过语义校验。")
	_expect_equal(failures, world.organizations.get_appointment_count(), 4, "四宗门应各有一条活动任职。")
	_expect_equal(failures, world.organizations.get_report_count(), 4, "四宗门应各有一条初始报告。")
	var taiheng: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var manager: Variant = world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	var ordinary_member: Variant = world.characters.get_character_by_definition_id(&"character_gu_changfeng")
	if taiheng == null or manager == null or ordinary_member == null:
		failures.append("M3.1权限测试缺少太衡宗或样本人物。")
		return
	_expect_equal(failures, taiheng.position_appointments.size(), 1, "太衡宗应有一条宗主任职。")
	_expect_equal(failures, taiheng.reports.size(), 1, "太衡宗应有一条初始报告。")
	var appointment: Variant = taiheng.position_appointments[0]
	var report: Variant = taiheng.reports[0]
	_expect_equal(failures, appointment.holder_character_runtime_id, manager.runtime_id, "宗主任职者应与管理者兼容索引一致。")
	_expect_true(failures, authority.has_permission(taiheng, manager.runtime_id, &"view_domain_reports"), "宗主应拥有查看领域报告权限。")
	_expect_false(failures, authority.has_permission(taiheng, ordinary_member.runtime_id, &"view_domain_reports"), "普通成员不得自动拥有报告权限。")
	_expect_equal(failures, authority.get_readable_reports(taiheng, manager.runtime_id, 0).size(), 1, "宗主应读取已送达本职位的有效报告。")
	_expect_equal(failures, authority.get_readable_reports(taiheng, ordinary_member.runtime_id, 0).size(), 0, "无职位成员不得读取报告。")

	var original_status: StringName = report.status
	report.status = &"sent"
	_expect_equal(failures, authority.get_readable_reports(taiheng, manager.runtime_id, 0).size(), 0, "未送达报告不得进入规划输入。")
	report.status = original_status
	var original_recipient: int = report.recipient_appointment_runtime_id
	report.recipient_appointment_runtime_id = 999999
	_expect_equal(failures, authority.get_readable_reports(taiheng, manager.runtime_id, 0).size(), 0, "发给其他任职的报告不得读取。")
	report.recipient_appointment_runtime_id = original_recipient
	var original_expiry: int = report.expires_sim_tick
	report.expires_sim_tick = 1
	_expect_equal(failures, authority.get_readable_reports(taiheng, manager.runtime_id, 1).size(), 0, "到达过期时刻的报告不得读取。")
	report.expires_sim_tick = original_expiry
	_expect_true(
		failures,
		world.organizations.validate_references(world.map_state, world.characters, world.items, world.event_store).is_empty(),
		"默认任职和报告引用应全部闭合。"
	)
	manager.life_state = &"dead"
	_expect_false(
		failures,
		world.organizations.validate_references(world.map_state, world.characters, world.items, world.event_store).is_empty(),
		"活动任职者死亡后引用校验必须失败。"
	)
	manager.life_state = &"alive"


func _test_invalid_permission_configuration(failures: Array[String]) -> void:
	var catalog := ConfigCatalog.new()
	catalog.store_csv_table(&"organization_position_definitions", [{
		"allows_delegation": false,
		"display_name": "坏职位",
		"management_support": 10,
		"permission_ids": "view_domain_reports|unknown_permission|view_domain_reports",
		"position_id": "position_invalid",
		"seat_limit": 1,
		"sort_order": 1,
	}])
	var authority: RefCounted = AUTHORITY_SCRIPT.new(catalog)
	_expect_false(failures, authority.get_errors().is_empty(), "未知或重复权限配置必须被拒绝。")


func _test_permission_is_scoped_to_recipient_appointment(failures: Array[String]) -> void:
	var catalog := ConfigCatalog.new()
	catalog.store_csv_table(&"organization_position_definitions", [
		_position_definition("position_viewer", "view_domain_reports", 1),
		_position_definition("position_clerk", "propose_issues", 1),
	])
	var authority: RefCounted = AUTHORITY_SCRIPT.new(catalog)
	var organization := ORGANIZATION_SCRIPT.new()
	organization.runtime_id = 10
	organization.position_appointments = [
		_appointment(101, 10, 20, &"position_viewer"),
		_appointment(102, 10, 20, &"position_clerk"),
	]
	organization.reports = [_report(201, &"report_clerk_only", 10, 20, 102)]
	_expect_true(failures, authority.has_permission(organization, 20, &"view_domain_reports"), "人物应通过查看者任职拥有报告权限。")
	_expect_equal(failures, authority.get_readable_reports(organization, 20, 0).size(), 0, "查看权限不得跨任职读取发给无权限职位的报告。")


func _test_seat_limit_validation(failures: Array[String]) -> void:
	var catalog := ConfigCatalog.new()
	catalog.store_csv_table(&"organization_position_definitions", [
		_position_definition("position_limited", "view_domain_reports", 1),
	])
	var authority: RefCounted = AUTHORITY_SCRIPT.new(catalog)
	var organization := ORGANIZATION_SCRIPT.new()
	organization.runtime_id = 10
	organization.position_appointments = [
		_appointment(101, 10, 20, &"position_limited"),
		_appointment(102, 10, 21, &"position_limited"),
	]
	_expect_false(failures, authority.validate_organization_positions(organization).is_empty(), "同一职位的活动任职数超过席位上限时必须失败。")


func _test_nested_canonical_order(failures: Array[String]) -> void:
	var organization := ORGANIZATION_SCRIPT.new()
	organization.runtime_id = 10
	organization.definition_id = &"organization_test"
	organization.display_name = "测试宗门"
	organization.manager_character_runtime_id = 20
	organization.base_location_runtime_id = 30
	organization.position_appointments = [_appointment(102, 10, 21), _appointment(101, 10, 20)]
	organization.reports = [_report(202, &"report_b", 10, 21, 102), _report(201, &"report_a", 10, 20, 101)]
	var canonical: Dictionary = organization.to_canonical_dict()
	_expect_equal(failures, canonical["position_appointments"][0]["runtime_id"], 101, "任职规范数组必须按运行ID排序。")
	_expect_equal(failures, canonical["reports"][0]["runtime_id"], 201, "报告规范数组必须按运行ID排序。")


func _test_save_restore_rebuilds_indexes(failures: Array[String]) -> void:
	var context := _new_world_context(failures)
	if context.is_empty():
		return
	var world: WorldState = context["world"]
	var catalog: ConfigCatalog = context["catalog"]
	var save_service: RefCounted = SAVE_SERVICE_SCRIPT.new()
	var restored_result: Dictionary = save_service.restore_from_envelope(save_service.create_envelope(world, catalog), catalog)
	if not restored_result.get("errors", []).is_empty():
		failures.append("M3.1存档恢复应成功：%s" % " | ".join(restored_result["errors"]))
		return
	var restored: WorldState = restored_result["world_state"]
	_expect_equal(failures, restored.organizations.get_appointment_count(), 4, "读档后任职索引应重建。")
	_expect_equal(failures, restored.organizations.get_report_count(), 4, "读档后报告索引应重建。")
	var taiheng: Variant = restored.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var appointment: Variant = taiheng.position_appointments[0]
	_expect_true(failures, restored.organizations.get_appointment(appointment.runtime_id) == appointment, "读档后应可按运行ID查询任职。")
	_expect_equal(
		failures,
		restored.organizations.get_active_appointment_runtime_ids_for_character(taiheng.manager_character_runtime_id),
		[appointment.runtime_id],
		"读档后人物活动任职索引应闭合。"
	)
	var authority: RefCounted = AUTHORITY_SCRIPT.new(catalog)
	_expect_equal(failures, authority.get_readable_reports(taiheng, taiheng.manager_character_runtime_id, restored.absolute_sim_tick).size(), 1, "读档后有限报告可读结果应一致。")


func _new_world_context(failures: Array[String]) -> Dictionary:
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result["errors"].is_empty():
		failures.append("M3.1配置加载失败：%s" % " | ".join(config_result["errors"]))
		return {}
	var catalog: ConfigCatalog = config_result["catalog"]
	var world := WorldState.new()
	world.initialize(271828, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not errors.is_empty():
		failures.append("M3.1默认建局失败：%s" % " | ".join(errors))
		return {}
	return {"catalog": catalog, "world": world}


func _appointment(runtime_id: int, organization_runtime_id: int, holder_runtime_id: int, position_definition_id: StringName = &"position_sect_leader") -> RefCounted:
	var value := APPOINTMENT_SCRIPT.new()
	value.runtime_id = runtime_id
	value.organization_runtime_id = organization_runtime_id
	value.position_definition_id = position_definition_id
	value.holder_character_runtime_id = holder_runtime_id
	return value


func _position_definition(position_id: String, permission_ids: String, seat_limit: int) -> Dictionary:
	return {
		"allows_delegation": false,
		"display_name": position_id,
		"management_support": 10,
		"permission_ids": permission_ids,
		"position_id": position_id,
		"seat_limit": seat_limit,
		"sort_order": 1,
	}


func _report(runtime_id: int, definition_id: StringName, organization_runtime_id: int, reporter_runtime_id: int, recipient_runtime_id: int) -> RefCounted:
	var value := REPORT_SCRIPT.new()
	value.runtime_id = runtime_id
	value.definition_id = definition_id
	value.organization_runtime_id = organization_runtime_id
	value.domain_id = &"internal_governance"
	value.reporter_character_runtime_id = reporter_runtime_id
	value.recipient_appointment_runtime_id = recipient_runtime_id
	value.subject_kind = &"organization"
	value.subject_runtime_id = organization_runtime_id
	value.fact_summary_code = &"test_fact"
	value.status = &"delivered"
	return value


func _expect_true(failures: Array[String], actual: bool, message: String) -> void:
	if not actual:
		failures.append(message)


func _expect_false(failures: Array[String], actual: bool, message: String) -> void:
	if actual:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
