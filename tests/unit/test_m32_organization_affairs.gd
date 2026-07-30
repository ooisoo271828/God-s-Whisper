extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")
const AFFAIR_SCRIPT := preload("res://src/sim/organizations/organization_affair_service.gd")
const QUERY_SCRIPT := preload("res://src/sim/queries/query_service.gd")
const SAVE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_six_domains_and_transport_issue(failures)
	_test_undelivered_report_does_not_trigger(failures)
	_test_issue_save_restore_and_query_evidence(failures)
	return failures


func _test_six_domains_and_transport_issue(failures: Array[String]) -> void:
	var context := _new_context(failures, 3201)
	if context.is_empty():
		return
	var world: WorldState = context["world"]
	var catalog: ConfigCatalog = context["catalog"]
	var affairs: RefCounted = AFFAIR_SCRIPT.new(catalog)
	_expect_true(failures, affairs.get_errors().is_empty(), "默认六类宗门事务配置应通过语义校验。")
	_expect_equal(failures, affairs.get_ordered_domain_ids().size(), 6, "宗门事务必须注册六个稳定领域。")
	var taiheng: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var report: Variant = taiheng.reports[0]
	var item: Variant = world.items.get_item(report.subject_runtime_id)
	_expect_true(failures, item != null, "太衡资源物流报告必须引用真实功法书。")
	_expect_equal(failures, world.organizations.get_issue_count(), 0, "建局不应越过组织规划阶段提前创建议题。")
	var original_location_id: int = item.location_runtime_id
	var orchestrator: RefCounted = context["orchestrator"]
	orchestrator.start_month()
	var phase_result: CommandExecutionResult = orchestrator.run_next_phase()
	_expect_true(failures, phase_result.is_accepted(), "首个组织规划阶段应成功。")
	_expect_equal(failures, world.organizations.get_issue_count(), 1, "合法飞地物品报告应创建一个资源物流议题。")
	_expect_equal(failures, taiheng.issues.size(), 1, "资源物流议题必须归属太衡宗。")
	var issue: Variant = taiheng.issues[0]
	_expect_equal(failures, issue.issue_type_id, &"transport_important_item", "首个议题类型应为重要物品转运。")
	_expect_equal(failures, issue.priority_tier, &"planned", "飞地功法书转运应进入计划档。")
	_expect_equal(failures, issue.source_report_runtime_ids, [report.runtime_id], "议题必须保留来源报告。")
	_expect_equal(failures, issue.eligible_candidates[0]["candidate_id"], "propose_transport_to_main_base", "议题应输出合法提议候选。")
	_expect_equal(failures, item.location_runtime_id, original_location_id, "创建议题不得移动功法书。")
	_expect_equal(failures, taiheng.last_affair_review.get("domain_reviews", []).size(), 6, "管理者审查应覆盖六个事务领域。")
	_expect_equal(failures, taiheng.last_affair_review.get("selected_issue_runtime_id", 0), issue.runtime_id, "管理者审查应稳定选择最高优先级活动议题。")
	_expect_equal(failures, _count_event_type(phase_result.events, &"organization_issue_created"), 1, "首次触发应记录一个议题领域事件。")
	for _phase_index: int in range(5):
		orchestrator.run_next_phase()
	orchestrator.start_month()
	var repeat_result: CommandExecutionResult = orchestrator.run_next_phase()
	_expect_equal(failures, world.organizations.get_issue_count(), 1, "相同报告在后续月份不得重复制造议题。")
	_expect_equal(failures, _count_event_type(repeat_result.events, &"organization_issue_created"), 0, "稳定合并不得重复发出创建事件。")


func _test_undelivered_report_does_not_trigger(failures: Array[String]) -> void:
	var context := _new_context(failures, 3202)
	if context.is_empty():
		return
	var world: WorldState = context["world"]
	var taiheng: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	taiheng.reports[0].status = &"sent"
	var orchestrator: RefCounted = context["orchestrator"]
	orchestrator.start_month()
	orchestrator.run_next_phase()
	_expect_equal(failures, world.organizations.get_issue_count(), 0, "未送达资源物流报告不得触发宗门议题。")
	var reviews: Array = taiheng.last_affair_review.get("domain_reviews", [])
	var resource_review: Dictionary = _find_domain_review(reviews, "resource_logistics")
	_expect_true(failures, resource_review.get("rejection_reasons", []).has("no_readable_resource_logistics_report"), "无合法报告时应输出稳定拒绝原因。")


func _test_issue_save_restore_and_query_evidence(failures: Array[String]) -> void:
	var context := _new_context(failures, 3203)
	if context.is_empty():
		return
	var world: WorldState = context["world"]
	var catalog: ConfigCatalog = context["catalog"]
	var calendar: CalendarService = context["calendar"]
	var orchestrator: RefCounted = context["orchestrator"]
	orchestrator.start_month()
	orchestrator.run_next_phase()
	var save_service: RefCounted = SAVE_SCRIPT.new()
	var restored_result: Dictionary = save_service.restore_from_envelope(save_service.create_envelope(world, catalog), catalog)
	if not restored_result.get("errors", []).is_empty():
		failures.append("M3.2议题存档恢复应成功：%s" % " | ".join(restored_result["errors"]))
		return
	var restored: WorldState = restored_result["world_state"]
	_expect_equal(failures, restored.organizations.get_issue_count(), 1, "读档后议题索引应重建。")
	var taiheng: Variant = restored.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var issue: Variant = taiheng.issues[0]
	_expect_true(failures, restored.organizations.get_issue(issue.runtime_id) == issue, "读档后应可按运行ID查询宗门议题。")
	var query: RefCounted = QUERY_SCRIPT.new(restored, calendar, catalog)
	var detail: RefCounted = query.get_organization_detail(taiheng.runtime_id)
	_expect_equal(failures, detail.issues.size(), 1, "宗门详情应显示活动议题。")
	_expect_equal(failures, detail.issues[0]["source_reports"].size(), 1, "议题快照应下钻到管理者可读来源报告。")
	_expect_equal(failures, detail.issues[0]["source_reports"][0]["fact_summary_code"], "important_item_at_outpost", "来源报告下钻应包含事实摘要。")
	detail.issues[0]["eligible_candidates"].clear()
	var fresh: RefCounted = query.get_organization_detail(taiheng.runtime_id)
	_expect_equal(failures, fresh.issues[0]["eligible_candidates"].size(), 1, "修改议题快照不得回写权威候选。")


func _new_context(failures: Array[String], seed: int) -> Dictionary:
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		failures.append("M3.2配置加载失败：%s" % " | ".join(config_result.errors))
		return {}
	var catalog: ConfigCatalog = config_result.catalog
	var calendar := CalendarService.new()
	var calendar_errors: Array[String] = calendar.load_tables(catalog.get_file_path(&"calendar_years"), catalog.get_file_path(&"calendar_months"))
	if not calendar_errors.is_empty():
		failures.append("M3.2历法加载失败：%s" % " | ".join(calendar_errors))
		return {}
	var world := WorldState.new()
	world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	var bootstrap_errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not bootstrap_errors.is_empty():
		failures.append("M3.2建局失败：%s" % " | ".join(bootstrap_errors))
		return {}
	return {
		"calendar": calendar,
		"catalog": catalog,
		"orchestrator": ORCHESTRATOR_SCRIPT.new(world, calendar, catalog),
		"world": world,
	}


func _find_domain_review(reviews: Array, domain_id: String) -> Dictionary:
	for review: Dictionary in reviews:
		if String(review.get("domain_id", "")) == domain_id:
			return review
	return {}


func _count_event_type(events: Array[DomainEvent], event_type: StringName) -> int:
	var count := 0
	for event: DomainEvent in events:
		if event.event_type == event_type:
			count += 1
	return count


func _expect_true(failures: Array[String], actual: bool, message: String) -> void:
	if not actual:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
