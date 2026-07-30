extends RefCounted

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const WORKBENCH_PATH: String = "res://src/ui/scenes/m1_workbench.tscn"


func run() -> Array[String]:
	var failures: Array[String] = []
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(3701)
	if not errors.is_empty():
		return ["M3.7会话初始化失败：%s" % " | ".join(errors)]
	var organization: RefCounted = _organization_by_definition_id(session, &"organization_taiheng")
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	var guard := 0
	while guard < 48:
		var detail: RefCounted = session.get_organization_detail(organization.runtime_id)
		if not detail.historical_tasks.is_empty() and detail.historical_tasks[0]["status"] == "closed":
			break
		var results: Array[CommandExecutionResult] = controller.run_to_next_month_boundary()
		if results.is_empty() or not results[-1].is_accepted():
			failures.append("M3.7样本在第%d个月推进失败。" % guard)
			return failures
		guard += 1
	_test_causal_snapshot(failures, session, organization.runtime_id)
	_test_organization_world_events(failures, session)
	_test_query_isolation(failures, session, organization.runtime_id)
	_test_workbench_links(failures, session, organization.runtime_id)
	return failures


func _test_causal_snapshot(failures: Array[String], session: SimulationSession, organization_runtime_id: int) -> void:
	var detail: RefCounted = session.get_organization_detail(organization_runtime_id)
	_expect_equal(failures, _task_type_count(detail.active_tasks, &"transport_important_item"), 0, "关闭后的运输任务不得继续显示在活动任务区。")
	_expect_equal(failures, detail.historical_tasks.size(), 1, "关闭任务应进入历史任务区。")
	if detail.historical_tasks.is_empty():
		return
	var task: Dictionary = detail.historical_tasks[0]
	var chain: Dictionary = task["causal_chain"]
	_expect_true(failures, not chain["source_reports"].is_empty(), "任务因果链应下钻到来源报告。")
	_expect_true(failures, not chain["source_issue"].is_empty(), "任务因果链应下钻到来源议题。")
	_expect_true(failures, not chain["source_decision"].is_empty(), "任务因果链应下钻到来源决议。")
	_expect_equal(failures, chain["reservations"].size(), 4, "任务因果链应显示人物、物品、预算和管理时间四类预留。")
	_expect_equal(failures, chain["commitment"].get("response"), "accepted", "任务因果链应显示人物回应。")
	_expect_equal(failures, chain["commitment"].get("execution_stance"), "best_effort", "任务因果链应显示独立执行立场。")
	_expect_true(failures, chain["execution_jobs"].size() >= 3, "任务因果链应显示真实移动、领取和交付Job。")
	_expect_equal(failures, chain["target_item"].get("location_runtime_id"), task["target_location_runtime_id"], "因果链应显示物品最终位于交付地点。")
	_expect_equal(failures, chain["outcome_evaluation"].get("result_code"), "objective_fully_completed", "因果链应显示成果评价。")
	_expect_equal(failures, chain["responsibility_evaluation"].get("result_code"), "no_observable_breach", "因果链应显示责任评价。")
	_expect_equal(failures, chain["account_entries"].size(), 2, "因果链应下钻到功绩和贡献两条账目。")


func _test_organization_world_events(failures: Array[String], session: SimulationSession) -> void:
	var feed: RefCounted = session.get_world_event_feed(120)
	var found_types: Dictionary = {}
	for entry: Dictionary in feed.entries:
		if entry.get("job_type") == "organization_event":
			found_types[String(entry.get("event_type", ""))] = true
	for event_type: String in [
		"organization_task_published", "organization_task_response_recorded", "organization_task_item_picked_up",
		"organization_task_completed", "organization_task_evaluated",
	]:
		_expect_true(failures, found_types.has(event_type), "世界要闻应包含重要组织事件%s。" % event_type)


func _test_query_isolation(failures: Array[String], session: SimulationSession, organization_runtime_id: int) -> void:
	var before_hash := session.calculate_state_hash()
	var detail: RefCounted = session.get_organization_detail(organization_runtime_id)
	detail.historical_tasks[0]["causal_chain"]["source_reports"].clear()
	detail.historical_tasks[0]["causal_chain"]["account_entries"][0]["amount"] = 999
	for _query_index: int in range(32):
		session.get_organization_detail(organization_runtime_id)
		session.get_world_event_feed(120)
	var fresh: RefCounted = session.get_organization_detail(organization_runtime_id)
	_expect_true(failures, not fresh.historical_tasks[0]["causal_chain"]["source_reports"].is_empty(), "修改因果链快照不得清空权威来源报告。")
	_expect_true(failures, fresh.historical_tasks[0]["causal_chain"]["account_entries"][0]["amount"] != 999, "修改账目下钻快照不得回写权威账目。")
	_expect_equal(failures, session.calculate_state_hash(), before_hash, "重复查询和快照篡改不得改变权威哈希或随机状态。")


func _test_workbench_links(failures: Array[String], session: SimulationSession, organization_runtime_id: int) -> void:
	var packed := load(WORKBENCH_PATH) as PackedScene
	var root: Node = packed.instantiate()
	var scene_tree := Engine.get_main_loop() as SceneTree
	scene_tree.root.add_child(root)
	var detail: RefCounted = session.get_organization_detail(organization_runtime_id)
	var task: Dictionary = detail.historical_tasks[0]
	var formatted: String = root.call("_format_organization_task_chain", task)
	_expect_true(failures, "[url=character:" in formatted, "任务详情应提供执行人物履历链接。")
	_expect_true(failures, "[url=location:" in formatted, "任务详情应提供相关地点链接。")
	var character_runtime_id := int(task["commitment"]["character_runtime_id"])
	root.call("_on_detail_meta_clicked", "character:%d" % character_runtime_id)
	_expect_equal(failures, root.get("_selection_kind"), &"character", "人物链接应选中执行人物。")
	var observation_tabs := root.find_child("ObservationTabs", true, false) as TabContainer
	_expect_equal(failures, observation_tabs.current_tab, 2, "人物链接应跳转人物履历页签。")
	root.call("_on_detail_meta_clicked", "location:%d" % int(task["source_location_runtime_id"]))
	_expect_equal(failures, root.get("_selection_kind"), &"location", "地点链接应选中相关地点。")
	_expect_equal(failures, observation_tabs.current_tab, 0, "地点链接应返回对象详情页签。")
	root.free()


func _organization_by_definition_id(session: SimulationSession, definition_id: StringName) -> RefCounted:
	for organization: RefCounted in session.get_organization_summaries():
		if organization.definition_id == definition_id:
			return organization
	return null


func _task_type_count(tasks: Array[Dictionary], task_type: StringName) -> int:
	var result := 0
	for task: Dictionary in tasks:
		if StringName(task.get("task_type", "")) == task_type:
			result += 1
	return result


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
