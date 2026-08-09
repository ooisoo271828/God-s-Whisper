extends RefCounted

const DETERMINISTIC_SORT := preload("res://src/sim/ordering/deterministic_sort.gd")

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")
const AFFAIR_SCRIPT := preload("res://src/sim/organizations/organization_affair_service.gd")
const DECISION_SCRIPT := preload("res://src/sim/organizations/organization_decision_service.gd")
const ISSUE_STATE_SCRIPT := preload("res://src/sim/state/organizations/organization_issue_state.gd")
const QUERY_SCRIPT := preload("res://src/sim/queries/query_service.gd")
const SAVE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_draft_and_activation(failures)
	_test_authority_and_exclusive_conflict(failures)
	_test_cancel_fulfill_and_expire(failures)
	_test_save_restore_and_query(failures)
	return failures


func _test_draft_and_activation(failures: Array[String]) -> void:
	var context := _new_context(failures, 3301)
	if context.is_empty():
		return
	var world: WorldState = context["world"]
	var taiheng: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var item: Variant = world.items.get_item(taiheng.reports[0].subject_runtime_id)
	var original_location_id: int = item.location_runtime_id
	var original_budget: int = int(taiheng.resources["management_budget_units"])
	var orchestrator: RefCounted = context["orchestrator"]
	orchestrator.start_month()
	var result: CommandExecutionResult = orchestrator.run_next_phase()
	_expect_true(failures, result.is_accepted(), "M3.3首个组织规划阶段应成功。")
	_expect_equal(failures, world.organizations.get_decision_count(), 1, "首次合法议题应形成一个决议草案。")
	_expect_equal(failures, world.organizations.get_reservation_count(), 4, "决议必须同时创建四类预留。")
	var decision: Variant = taiheng.decisions[0]
	_expect_equal(failures, decision.status, &"draft", "管理Job完成前决议必须保持草案。")
	_expect_equal(failures, decision.permission_basis_ids, [&"approve_budget", &"form_decisions", &"reserve_items"], "决议应固化稳定排序的权限依据。")
	var reservation_kinds := _reservation_kinds(taiheng)
	_expect_true(failures, reservation_kinds.size() == 4 and reservation_kinds.has(&"budget_amount") and reservation_kinds.has(&"character_slot") and reservation_kinds.has(&"item_exclusive") and reservation_kinds.has(&"management_time"), "预留类型必须完整且互不重复。")
	_expect_equal(failures, _count_reservation_status(taiheng, &"active"), 1, "草案期只有管理时间预留应生效。")
	_expect_equal(failures, _count_reservation_status(taiheng, &"proposed"), 3, "草案期人物、物品和预算预留应待激活。")
	var manager: Variant = world.characters.get_character(decision.approver_character_runtime_id)
	var job: Variant = _find_job(manager, decision.management_job_runtime_id)
	_expect_true(failures, job != null and job.job_type == &"organization_management" and job.status == &"running", "批准过程必须成为真实前台管理Job。")
	_expect_equal(failures, item.location_runtime_id, original_location_id, "形成决议和预留不得提前移动物品。")
	_expect_equal(failures, int(taiheng.resources["management_budget_units"]), original_budget, "形成决议和预留不得提前扣除预算。")
	_expect_equal(failures, _count_event_type(result.events, &"organization_decision_drafted"), 1, "草案形成必须留下领域事件。")
	_run_to_next_month_job_phase(orchestrator)
	_expect_equal(failures, decision.status, &"active", "管理Job完成后决议应进入活动状态。")
	_expect_equal(failures, _count_reservation_status(taiheng, &"consumed"), 1, "管理时间应在批准完成时消耗。")
	_expect_equal(failures, _count_reservation_status(taiheng, &"active"), 3, "人物、物品和预算预留应随决议激活。")
	_expect_equal(failures, item.location_runtime_id, original_location_id, "决议激活仍不得越界执行物品转运。")
	_expect_equal(failures, int(taiheng.resources["management_budget_units"]), original_budget, "决议激活仍不得提前扣除预算。")


func _test_authority_and_exclusive_conflict(failures: Array[String]) -> void:
	var context := _new_context(failures, 3302)
	if context.is_empty():
		return
	var world: WorldState = context["world"]
	var catalog: ConfigCatalog = context["catalog"]
	var taiheng: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var orchestrator: RefCounted = context["orchestrator"]
	orchestrator.start_month()
	orchestrator.run_next_phase()
	var original_issue: Variant = taiheng.issues[0]
	var second_issue: RefCounted = _copy_issue(world, original_issue)
	_expect_true(failures, world.organizations.add_issue(taiheng.runtime_id, second_issue), "测试用第二议题应能加入权威集合。")
	var service: RefCounted = DECISION_SCRIPT.new(catalog)
	var ordinary_member_id: int = _first_non_manager_member(taiheng)
	var unauthorized: Dictionary = service.propose_decision_for_issue(world, taiheng, second_issue, &"propose_transport_to_main_base", ordinary_member_id)
	_expect_true(failures, unauthorized["rejection_reasons"].has("authorized_manager_unavailable"), "普通成员不得绕过职位权限形成决议。")
	var conflict: Dictionary = service.propose_decision_for_issue(world, taiheng, second_issue, &"propose_transport_to_main_base", taiheng.manager_character_runtime_id)
	_expect_true(failures, conflict["rejection_reasons"].has("item_already_reserved"), "同一物品的第二个排他预留必须被拒绝。")

	var dead_context := _new_context(failures, 3303)
	if dead_context.is_empty():
		return
	var dead_world: WorldState = dead_context["world"]
	var dead_catalog: ConfigCatalog = dead_context["catalog"]
	var dead_org: Variant = dead_world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	AFFAIR_SCRIPT.new(dead_catalog).review_and_upsert(dead_world, dead_org, dead_org.reports)
	dead_world.characters.get_character(dead_org.manager_character_runtime_id).life_state = &"dead"
	var dead_result: Dictionary = DECISION_SCRIPT.new(dead_catalog).process_organization(dead_world, dead_org)
	_expect_equal(failures, dead_org.decisions.size(), 0, "管理者死亡且无人代行时不得形成决议。")
	_expect_true(failures, dead_result.get("errors", []).is_empty() and dead_org.last_decision_review.get("rejection_reasons", []).has("authorized_manager_unavailable"), "无人授权时应输出稳定拒绝原因。")


func _test_cancel_fulfill_and_expire(failures: Array[String]) -> void:
	var cancel_context := _new_context(failures, 3304)
	if cancel_context.is_empty():
		return
	var cancel_world: WorldState = cancel_context["world"]
	var cancel_org: Variant = cancel_world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var cancel_orchestrator: RefCounted = cancel_context["orchestrator"]
	cancel_orchestrator.start_month()
	cancel_orchestrator.run_next_phase()
	var cancel_decision: Variant = cancel_org.decisions[0]
	var cancel_service: RefCounted = DECISION_SCRIPT.new(cancel_context["catalog"])
	_expect_true(failures, cancel_service.cancel_decision(cancel_world, cancel_decision.runtime_id).is_empty(), "开放决议应可取消。")
	_expect_equal(failures, cancel_decision.status, &"cancelled", "取消后决议应终结。")
	_expect_equal(failures, _count_reservation_status(cancel_org, &"released"), 4, "取消必须释放全部阻塞预留。")
	var cancel_manager: Variant = cancel_world.characters.get_character(cancel_decision.approver_character_runtime_id)
	_expect_equal(failures, cancel_manager.decision_state.foreground_job_runtime_id, 0, "取消草案必须解除管理者前台Job。")

	var fulfill_context := _new_context(failures, 3305)
	if fulfill_context.is_empty():
		return
	var fulfill_world: WorldState = fulfill_context["world"]
	var fulfill_org: Variant = fulfill_world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var fulfill_orchestrator: RefCounted = fulfill_context["orchestrator"]
	fulfill_orchestrator.start_month()
	fulfill_orchestrator.run_next_phase()
	var fulfill_decision: Variant = fulfill_org.decisions[0]
	var original_budget: int = int(fulfill_org.resources["management_budget_units"])
	_run_to_next_month_job_phase(fulfill_orchestrator)
	var fulfill_service: RefCounted = DECISION_SCRIPT.new(fulfill_context["catalog"])
	_expect_true(failures, fulfill_service.fulfill_decision(fulfill_world, fulfill_decision.runtime_id).is_empty(), "活动决议应可履行。")
	_expect_equal(failures, fulfill_decision.status, &"fulfilled", "履行后决议应进入已履行状态。")
	_expect_equal(failures, int(fulfill_org.resources["management_budget_units"]), original_budget - fulfill_decision.budget_amount, "预算只能在履行时实际扣除。")
	_expect_equal(failures, _count_reservation_status(fulfill_org, &"consumed"), 4, "履行后四类预留都应有已消耗证据。")
	_expect_true(failures, fulfill_service.close_decision(fulfill_world, fulfill_decision.runtime_id).is_empty(), "终结决议应可归档关闭。")
	_expect_equal(failures, fulfill_decision.status, &"closed", "归档后决议应进入关闭状态。")

	var expire_context := _new_context(failures, 3306)
	if expire_context.is_empty():
		return
	var expire_world: WorldState = expire_context["world"]
	var expire_org: Variant = expire_world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var expire_orchestrator: RefCounted = expire_context["orchestrator"]
	expire_orchestrator.start_month()
	expire_orchestrator.run_next_phase()
	var expire_decision: Variant = expire_org.decisions[0]
	expire_org.reservations[0].period_end_sim_tick = expire_world.absolute_sim_tick
	DECISION_SCRIPT.new(expire_context["catalog"]).expire_due_reservations(expire_world, expire_org)
	_expect_equal(failures, expire_decision.status, &"failed", "任一阻塞预留到期应使开放决议失败。")
	_expect_equal(failures, _count_blocking_reservations(expire_org), 0, "联动失败必须释放其余阻塞预留。")


func _test_save_restore_and_query(failures: Array[String]) -> void:
	var context := _new_context(failures, 3307)
	if context.is_empty():
		return
	var world: WorldState = context["world"]
	var catalog: ConfigCatalog = context["catalog"]
	var orchestrator: RefCounted = context["orchestrator"]
	orchestrator.start_month()
	orchestrator.run_next_phase()
	var save_service: RefCounted = SAVE_SCRIPT.new()
	var restored_result: Dictionary = save_service.restore_from_envelope(save_service.create_envelope(world, catalog), catalog)
	if not restored_result.get("errors", []).is_empty():
		failures.append("M3.3决议存档恢复应成功：%s" % " | ".join(restored_result["errors"]))
		return
	var restored: WorldState = restored_result["world_state"]
	_expect_equal(failures, restored.organizations.get_decision_count(), 1, "读档后决议索引应重建。")
	_expect_equal(failures, restored.organizations.get_reservation_count(), 4, "读档后预留索引应重建。")
	var taiheng: Variant = restored.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var decision: Variant = taiheng.decisions[0]
	_expect_true(failures, restored.organizations.get_decision(decision.runtime_id) == decision, "读档后应可按运行ID查询决议。")
	var query: RefCounted = QUERY_SCRIPT.new(restored, context["calendar"], catalog)
	var detail: RefCounted = query.get_organization_detail(taiheng.runtime_id)
	_expect_equal(failures, detail.decisions.size(), 1, "宗门详情应显示决议。")
	_expect_equal(failures, detail.reservations.size(), 4, "宗门详情应显示四类预留。")
	_expect_equal(failures, detail.decisions[0]["management_job_status"], "running", "决议快照应关联真实管理Job状态。")
	detail.reservations[0]["status"] = "tampered"
	_expect_true(failures, query.get_organization_detail(taiheng.runtime_id).reservations[0]["status"] != "tampered", "修改预留快照不得回写权威状态。")


func _new_context(failures: Array[String], seed: int) -> Dictionary:
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		failures.append("M3.3配置加载失败：%s" % " | ".join(config_result.errors))
		return {}
	var catalog: ConfigCatalog = config_result.catalog
	var calendar := CalendarService.new()
	var calendar_errors: Array[String] = calendar.load_tables(catalog.get_file_path(&"calendar_years"), catalog.get_file_path(&"calendar_months"))
	if not calendar_errors.is_empty():
		failures.append("M3.3历法加载失败：%s" % " | ".join(calendar_errors))
		return {}
	var world := WorldState.new()
	world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	var bootstrap_errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not bootstrap_errors.is_empty():
		failures.append("M3.3建局失败：%s" % " | ".join(bootstrap_errors))
		return {}
	return {"calendar": calendar, "catalog": catalog, "orchestrator": ORCHESTRATOR_SCRIPT.new(world, calendar, catalog), "world": world}


func _run_to_next_month_job_phase(orchestrator: RefCounted) -> void:
	for _phase_index: int in range(5):
		orchestrator.run_next_phase()
	orchestrator.start_month()
	for _phase_index: int in range(3):
		orchestrator.run_next_phase()


func _copy_issue(world: WorldState, source: Variant) -> RefCounted:
	var issue := ISSUE_STATE_SCRIPT.new()
	issue.runtime_id = world.allocate_runtime_id()
	issue.organization_runtime_id = source.organization_runtime_id
	issue.merge_key = "%s:duplicate" % source.merge_key
	issue.issue_type_id = source.issue_type_id
	issue.domain_id = source.domain_id
	issue.subject_kind = source.subject_kind
	issue.subject_runtime_id = source.subject_runtime_id
	issue.priority_tier = source.priority_tier
	issue.first_seen_sim_tick = world.absolute_sim_tick
	issue.last_seen_sim_tick = world.absolute_sim_tick
	issue.deadline_sim_tick = source.deadline_sim_tick
	issue.source_report_runtime_ids.assign(source.source_report_runtime_ids)
	issue.eligible_candidates.assign(source.eligible_candidates)
	issue.last_reason_code = &"test_duplicate_subject"
	return issue


func _find_job(character: Variant, runtime_id: int) -> Variant:
	for job: Variant in character.decision_state.jobs:
		if job.runtime_id == runtime_id:
			return job
	return null


func _first_non_manager_member(organization: Variant) -> int:
	for character_runtime_id: int in organization.member_character_runtime_ids:
		if character_runtime_id != organization.manager_character_runtime_id:
			return character_runtime_id
	return 0


func _reservation_kinds(organization: Variant) -> Array[StringName]:
	var result: Array[StringName] = []
	for reservation: RefCounted in organization.reservations:
		result.append(reservation.reservation_kind)
	# StringName 默认排序比指针地址，断言必须用字典序才稳定。
	DETERMINISTIC_SORT.string_names_in_place(result)
	return result


func _count_reservation_status(organization: Variant, status: StringName) -> int:
	var result := 0
	for reservation: RefCounted in organization.reservations:
		if reservation.status == status:
			result += 1
	return result


func _count_blocking_reservations(organization: Variant) -> int:
	var result := 0
	for reservation: RefCounted in organization.reservations:
		if reservation.is_blocking():
			result += 1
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
