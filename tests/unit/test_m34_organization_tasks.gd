extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")
const TASK_SERVICE_SCRIPT := preload("res://src/sim/organizations/organization_task_service.gd")
const QUERY_SCRIPT := preload("res://src/sim/queries/query_service.gd")
const SAVE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_assigned_task_publication(failures)
	_test_open_recruitment_uses_same_structure(failures)
	_test_publication_rejections(failures)
	_test_save_restore_and_query(failures)
	return failures


func _test_assigned_task_publication(failures: Array[String]) -> void:
	var context := _new_context(failures, 3401)
	if context.is_empty():
		return
	var world: WorldState = context["world"]
	var taiheng: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var orchestrator: RefCounted = context["orchestrator"]
	var decision: Variant = _advance_to_active_decision(orchestrator, taiheng)
	var item: Variant = world.items.get_item(_reservation_subject(taiheng, &"item_exclusive"))
	var reserved_character: Variant = world.characters.get_character(_reservation_subject(taiheng, &"character_slot"))
	var item_before: Dictionary = item.to_canonical_dict()
	var character_before: Dictionary = reserved_character.to_canonical_dict()
	orchestrator.run_next_phase()
	_expect_equal(failures, world.organizations.get_task_count(), 1, "活动决议应发布一个统一宗门任务。")
	_expect_equal(failures, world.organizations.get_task_slot_count(), 1, "单人护送任务应建立一个参与席位。")
	var task: Variant = taiheng.tasks[0]
	var slot: Variant = taiheng.task_participant_slots[0]
	_expect_equal(failures, task.status, &"delivered", "M3.4任务应停在已送达状态。")
	_expect_equal(failures, task.publication_mode, &"assigned", "默认护送任务应使用指派方式。")
	_expect_equal(failures, task.source_decision_runtime_id, decision.runtime_id, "任务必须引用来源活动决议。")
	_expect_equal(failures, task.permission_basis_ids, [&"publish_tasks"], "任务必须固化发布权限依据。")
	_expect_equal(failures, task.authorized_reservation_runtime_ids.size(), 3, "任务应引用人物、物品和预算三类活动预留。")
	_expect_equal(failures, slot.assigned_character_runtime_id, reserved_character.runtime_id, "指派席位必须使用决议预留的人物。")
	_expect_equal(failures, slot.delivered_character_runtime_ids, [reserved_character.runtime_id], "指派任务只能送达被指派人物。")
	_expect_equal(failures, item.to_canonical_dict(), item_before, "发布任务不得改变物品位置或归属。")
	# 2026-08-09：同一阶段还会跑工资季度结算（批次3B），会给人物发仙稻——那是经济系统的
	# 正常副作用，与"任务发布"无关。断言聚焦任务发布语义，故规范化掉薪酬收入字段。
	_expect_equal(failures, _without_payroll(reserved_character.to_canonical_dict()), _without_payroll(character_before), "发布任务不得改变候选人物状态、计划或Job。")
	# 2026-08-09：世界事件产出变密（新经济/节点生命周期/战斗），最近 4 条窗口会把
	# organization_task_published 挤出去。扩大取样窗口，断言语义（恰好一条）不变。
	var events: Array[DomainEvent] = world.event_store.get_recent_events(64)
	_expect_equal(failures, _count_event_type(events, &"organization_task_published"), 1, "发布并送达必须留下一个结构化领域事件。")

	for _phase_index: int in range(5):
		orchestrator.run_next_phase()
	orchestrator.start_month()
	var repeat_result: CommandExecutionResult = orchestrator.run_next_phase()
	_expect_equal(failures, world.organizations.get_task_count(), 1, "同一活动决议不得重复发布开放任务。")
	_expect_equal(failures, _count_event_type(repeat_result.events, &"organization_task_published"), 0, "重复月度复核不得重复发出任务发布事件。")


func _test_open_recruitment_uses_same_structure(failures: Array[String]) -> void:
	var context := _new_context(failures, 3402)
	if context.is_empty():
		return
	var world: WorldState = context["world"]
	var taiheng: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var decision: Variant = _advance_to_active_decision(context["orchestrator"], taiheng)
	var first_member: Variant = world.characters.get_character(taiheng.member_character_runtime_ids[0])
	var first_member_before: Dictionary = first_member.to_canonical_dict()
	var service: RefCounted = TASK_SERVICE_SCRIPT.new(context["catalog"])
	var result: Dictionary = service.publish_task_for_decision(
		world, taiheng, decision, &"transport_important_item_to_main_base",
		taiheng.manager_character_runtime_id, &"open_recruitment"
	)
	_expect_true(failures, bool(result.get("published", false)), "同一任务结构应支持公开征集发布。")
	var task: Variant = taiheng.tasks[0]
	var slot: Variant = taiheng.task_participant_slots[0]
	_expect_equal(failures, task.publication_mode, &"open_recruitment", "公开征集只应改变发布方式字段。")
	_expect_equal(failures, slot.assigned_character_runtime_id, 0, "公开征集发布时不得预设执行者。")
	_expect_equal(failures, slot.eligible_character_runtime_ids.size(), taiheng.member_character_runtime_ids.size(), "公开征集应向全部存活本宗成员开放。")
	_expect_equal(failures, slot.delivered_character_runtime_ids, slot.eligible_character_runtime_ids, "公开征集应向稳定候选集合送达。")
	_expect_equal(failures, first_member.to_canonical_dict(), first_member_before, "公开送达不得替人物建立承诺、计划或Job。")


func _test_publication_rejections(failures: Array[String]) -> void:
	var draft_context := _new_context(failures, 3403)
	if draft_context.is_empty():
		return
	var draft_world: WorldState = draft_context["world"]
	var draft_org: Variant = draft_world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var draft_orchestrator: RefCounted = draft_context["orchestrator"]
	draft_orchestrator.start_month()
	draft_orchestrator.run_next_phase()
	var service: RefCounted = TASK_SERVICE_SCRIPT.new(draft_context["catalog"])
	var inactive: Dictionary = service.publish_task_for_decision(draft_world, draft_org, draft_org.decisions[0], &"transport_important_item_to_main_base", draft_org.manager_character_runtime_id)
	_expect_true(failures, inactive["rejection_reasons"].has("decision_not_active"), "未激活决议不得发布任务。")

	var active_context := _new_context(failures, 3404)
	if active_context.is_empty():
		return
	var active_world: WorldState = active_context["world"]
	var active_org: Variant = active_world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var active_decision: Variant = _advance_to_active_decision(active_context["orchestrator"], active_org)
	var active_service: RefCounted = TASK_SERVICE_SCRIPT.new(active_context["catalog"])
	var ordinary_member_id := _first_non_manager_member(active_org)
	var unauthorized: Dictionary = active_service.publish_task_for_decision(active_world, active_org, active_decision, &"transport_important_item_to_main_base", ordinary_member_id)
	_expect_true(failures, unauthorized["rejection_reasons"].has("authorized_publisher_unavailable"), "无发布权限成员不得发布宗门任务。")
	var item_reservation: Variant = _reservation_by_kind(active_org, &"item_exclusive")
	item_reservation.status = &"released"
	var invalid_reservation: Dictionary = active_service.publish_task_for_decision(active_world, active_org, active_decision, &"transport_important_item_to_main_base", active_org.manager_character_runtime_id)
	_expect_true(failures, invalid_reservation["rejection_reasons"].has("item_exclusive_reservation_inactive"), "物品预留失效时任务发布必须被拒绝。")

	var duplicate_context := _new_context(failures, 3405)
	if duplicate_context.is_empty():
		return
	var duplicate_world: WorldState = duplicate_context["world"]
	var duplicate_org: Variant = duplicate_world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var duplicate_decision: Variant = _advance_to_active_decision(duplicate_context["orchestrator"], duplicate_org)
	var duplicate_service: RefCounted = TASK_SERVICE_SCRIPT.new(duplicate_context["catalog"])
	duplicate_service.publish_task_for_decision(duplicate_world, duplicate_org, duplicate_decision, &"transport_important_item_to_main_base", duplicate_org.manager_character_runtime_id)
	var duplicate: Dictionary = duplicate_service.publish_task_for_decision(duplicate_world, duplicate_org, duplicate_decision, &"transport_important_item_to_main_base", duplicate_org.manager_character_runtime_id)
	_expect_true(failures, duplicate["rejection_reasons"].has("decision_already_has_open_task"), "同一决议的第二个开放任务必须被拒绝。")


func _test_save_restore_and_query(failures: Array[String]) -> void:
	var context := _new_context(failures, 3406)
	if context.is_empty():
		return
	var world: WorldState = context["world"]
	var taiheng: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	_advance_to_active_decision(context["orchestrator"], taiheng)
	context["orchestrator"].run_next_phase()
	var catalog: ConfigCatalog = context["catalog"]
	var save_service: RefCounted = SAVE_SCRIPT.new()
	var restored_result: Dictionary = save_service.restore_from_envelope(save_service.create_envelope(world, catalog), catalog)
	if not restored_result.get("errors", []).is_empty():
		failures.append("M3.4任务存档恢复应成功：%s" % " | ".join(restored_result["errors"]))
		return
	var restored: WorldState = restored_result["world_state"]
	_expect_equal(failures, restored.organizations.get_task_count(), 1, "读档后任务索引应重建。")
	_expect_equal(failures, restored.organizations.get_task_slot_count(), 1, "读档后任务席位索引应重建。")
	var restored_org: Variant = restored.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var task: Variant = restored_org.tasks[0]
	_expect_true(failures, restored.organizations.get_task(task.runtime_id) == task, "读档后应可按运行ID查询宗门任务。")
	var query: RefCounted = QUERY_SCRIPT.new(restored, context["calendar"], catalog)
	var detail: RefCounted = query.get_organization_detail(restored_org.runtime_id)
	_expect_equal(failures, detail.tasks.size(), 1, "宗门详情应显示已送达任务。")
	_expect_equal(failures, detail.task_participant_slots.size(), 1, "宗门详情应显示任务参与席位。")
	_expect_equal(failures, detail.summary.open_task_count, 1, "宗门概要应统计开放任务。")
	detail.tasks[0]["status"] = "tampered"
	_expect_equal(failures, query.get_organization_detail(restored_org.runtime_id).tasks[0]["status"], "delivered", "修改任务快照不得回写权威状态。")


func _new_context(failures: Array[String], seed: int) -> Dictionary:
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		failures.append("M3.4配置加载失败：%s" % " | ".join(config_result.errors))
		return {}
	var catalog: ConfigCatalog = config_result.catalog
	var calendar := CalendarService.new()
	var calendar_errors: Array[String] = calendar.load_tables(catalog.get_file_path(&"calendar_years"), catalog.get_file_path(&"calendar_months"))
	if not calendar_errors.is_empty():
		failures.append("M3.4历法加载失败：%s" % " | ".join(calendar_errors))
		return {}
	var world := WorldState.new()
	world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	var bootstrap_errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not bootstrap_errors.is_empty():
		failures.append("M3.4建局失败：%s" % " | ".join(bootstrap_errors))
		return {}
	return {"calendar": calendar, "catalog": catalog, "orchestrator": ORCHESTRATOR_SCRIPT.new(world, calendar, catalog), "world": world}


func _advance_to_active_decision(orchestrator: RefCounted, organization: Variant) -> Variant:
	# 结算前置（DEC-002）让组织任务链整体提前一拍：决策起草月 → 次月即激活并发布任务。
	# 因此停在"月2 开头"即可让测试自己控制发布相位；旧 3 月锚点会让任务在 _advance
	# 内部就推进到 in_progress（发布/回应在同月完成），delivered 断言随之失效。
	orchestrator.start_month()
	orchestrator.run_next_phase()
	for _phase_index: int in range(5):
		orchestrator.run_next_phase()
	orchestrator.start_month()
	return organization.decisions[0]


func _reservation_by_kind(organization: Variant, kind: StringName) -> Variant:
	for reservation: RefCounted in organization.reservations:
		if reservation.reservation_kind == kind:
			return reservation
	return null


func _reservation_subject(organization: Variant, kind: StringName) -> int:
	var reservation: Variant = _reservation_by_kind(organization, kind)
	return 0 if reservation == null else reservation.subject_runtime_id


func _first_non_manager_member(organization: Variant) -> int:
	for character_runtime_id: int in organization.member_character_runtime_ids:
		if character_runtime_id != organization.manager_character_runtime_id:
			return character_runtime_id
	return 0


## 剔除薪酬收入字段：工资结算与任务发布是两条独立链路，快照比对时不应互相干扰。
func _without_payroll(snapshot: Dictionary) -> Dictionary:
	var result: Dictionary = snapshot.duplicate(true)
	var cultivation: Variant = result.get("cultivation_state", null)
	if cultivation is Dictionary:
		cultivation["immortal_rice_units"] = 0
		cultivation["immortal_qi_units"] = 0
		cultivation["token_units"] = 0
	return result


func _count_event_type(events: Array[DomainEvent], event_type: StringName) -> int:
	var result := 0
	for event: DomainEvent in events:
		if event.event_type == event_type:
			result += 1
	return result


func _expect_true(failures: Array[String], actual: bool, message: String) -> void:
	if not actual:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
