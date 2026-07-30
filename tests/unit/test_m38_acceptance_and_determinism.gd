extends RefCounted

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const CATALOG_PATH: String = "res://tests/scenarios/m3_acceptance_catalog.json"
const SAVE_PATH: String = "user://m38_task_midpoint.gwsave"


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_acceptance_catalog(failures)
	_test_mid_task_save_equivalence(failures)
	_cleanup_save_file()
	return failures


func _test_acceptance_catalog(failures: Array[String]) -> void:
	var file := FileAccess.open(CATALOG_PATH, FileAccess.READ)
	if file == null:
		failures.append("M3.8应提供统一A—H验收场景目录。")
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary or not parsed.get("scenarios") is Array:
		failures.append("M3.8验收场景目录格式无效。")
		return
	var ids: Array[String] = []
	for raw_scenario: Variant in parsed["scenarios"]:
		var scenario: Dictionary = raw_scenario
		ids.append(String(scenario.get("id", "")))
		_expect_true(failures, not String(scenario.get("display_name", "")).is_empty(), "每个M3验收场景必须有显示名称。")
		_expect_true(failures, not String(scenario.get("evidence", "")).is_empty(), "每个M3验收场景必须声明可观察证据。")
		_expect_true(failures, ResourceLoader.exists(String(scenario.get("test_suite", ""))), "M3验收场景必须引用可加载的正式规则测试套件。")
	ids.sort()
	_expect_equal(failures, ids, ["A", "B", "C", "D", "E", "F", "G", "H"], "M3验收目录必须恰好覆盖A—H。")
	_expect_true(failures, ResourceLoader.exists("res://tests/m3_acceptance_runner.gd"), "M3.8应提供独立验收运行入口。")


func _test_mid_task_save_equivalence(failures: Array[String]) -> void:
	var continuous := SimulationSession.new()
	var errors: Array[String] = continuous.initialize(3808)
	if not errors.is_empty():
		failures.append("M3.8任务中途等价样本初始化失败：%s" % " | ".join(errors))
		return
	var continuous_controller := RUN_CONTROLLER_SCRIPT.new(continuous)
	continuous_controller.set_display_speed(&"fast")
	var organization_runtime_id := _organization_runtime_id(continuous, &"organization_taiheng")
	var guard := 0
	while not _has_task_stage(continuous, organization_runtime_id, "return_to_target") and guard < 48:
		_run_one_month(failures, continuous_controller, "到达任务存档中点")
		guard += 1
	_expect_true(failures, _has_task_stage(continuous, organization_runtime_id, "return_to_target"), "M3.8样本应到达已领取、正在返程的存档中点。")
	if not _has_task_stage(continuous, organization_runtime_id, "return_to_target"):
		return
	var midpoint_hash := continuous.calculate_state_hash()
	for _query_index: int in range(24):
		continuous.get_organization_detail(organization_runtime_id)
		continuous.get_world_event_feed(120)
	_expect_equal(failures, continuous.calculate_state_hash(), midpoint_hash, "任务中途重复查询不得改变权威状态或随机流。")
	errors = continuous.save_game(SAVE_PATH)
	_expect_true(failures, errors.is_empty(), "任务中途应能成功存档：%s" % " | ".join(errors))
	if not errors.is_empty():
		return
	var months_to_close := 0
	while not _task_is_closed(continuous, organization_runtime_id) and months_to_close < 48:
		_run_one_month(failures, continuous_controller, "不中断路径完成任务")
		months_to_close += 1
	_expect_true(failures, _task_is_closed(continuous, organization_runtime_id), "不中断路径应完成并关闭任务。")

	var restored := SimulationSession.new()
	errors = restored.load_game(SAVE_PATH)
	_expect_true(failures, errors.is_empty(), "新会话应读取任务中途存档：%s" % " | ".join(errors))
	if not errors.is_empty():
		return
	_expect_equal(failures, restored.calculate_state_hash(), midpoint_hash, "刚读入的任务中途状态必须与落盘前完全一致。")
	var restored_controller := RUN_CONTROLLER_SCRIPT.new(restored)
	restored_controller.set_display_speed(&"slow")
	for _month_index: int in range(months_to_close):
		_run_one_month(failures, restored_controller, "读档路径完成任务")
	_expect_true(failures, _task_is_closed(restored, organization_runtime_id), "读档路径应在相同月数后关闭任务。")
	_expect_equal(failures, restored.calculate_state_hash(), continuous.calculate_state_hash(), "任务中途存读档继续运行必须与不中断路径最终哈希一致。")
	var expected: WorldOverviewSnapshot = continuous.get_world_overview()
	var actual: WorldOverviewSnapshot = restored.get_world_overview()
	_expect_equal(failures, actual.absolute_sim_tick, expected.absolute_sim_tick, "两条任务路径最终时刻必须一致。")
	_expect_equal(failures, actual.event_count, expected.event_count, "两条任务路径事件数必须一致。")
	_expect_equal(failures, actual.next_runtime_id, expected.next_runtime_id, "两条任务路径下一运行ID必须一致。")
	var final_detail: RefCounted = restored.get_organization_detail(organization_runtime_id)
	_expect_equal(failures, _open_transport_task_count(final_detail), 0, "完成链不得留下永久开放的运输任务。")
	_expect_equal(failures, _blocking_transport_reservation_count(final_detail), 0, "完成链不得留下运输决议的永久阻塞预留。")
	print("M3_TASK_SAVE_EQUIVALENCE seed=3808 midpoint_hash=%s final_hash=%s months_to_close=%d" % [midpoint_hash, restored.calculate_state_hash(), months_to_close])


func _organization_runtime_id(session: SimulationSession, definition_id: StringName) -> int:
	for organization: RefCounted in session.get_organization_summaries():
		if organization.definition_id == definition_id:
			return organization.runtime_id
	return 0


func _has_task_stage(session: SimulationSession, organization_runtime_id: int, stage: String) -> bool:
	var detail: RefCounted = session.get_organization_detail(organization_runtime_id)
	for task: Dictionary in detail.active_tasks:
		if String(task.get("commitment", {}).get("stage", "")) == stage:
			return true
	return false


func _task_is_closed(session: SimulationSession, organization_runtime_id: int) -> bool:
	var detail: RefCounted = session.get_organization_detail(organization_runtime_id)
	return not detail.historical_tasks.is_empty() and detail.historical_tasks[0]["status"] == "closed"


func _open_transport_task_count(detail: RefCounted) -> int:
	var count := 0
	for task: Dictionary in detail.active_tasks:
		if StringName(task.get("task_type", "")) == &"transport_important_item":
			count += 1
	return count


func _blocking_transport_reservation_count(detail: RefCounted) -> int:
	var transport_decision_ids: Dictionary = {}
	for decision: Dictionary in detail.decisions:
		if StringName(decision.get("decision_type", "")) == &"transport_important_item":
			transport_decision_ids[int(decision.get("runtime_id", 0))] = true
	var count := 0
	for reservation: Dictionary in detail.reservations:
		if transport_decision_ids.has(int(reservation.get("decision_runtime_id", 0))) and String(reservation.get("status", "")) in ["proposed", "active"]:
			count += 1
	return count


func _run_one_month(failures: Array[String], controller: RefCounted, context: String) -> void:
	var results: Array[CommandExecutionResult] = controller.run_to_next_month_boundary()
	if results.is_empty() or not results[-1].is_accepted():
		failures.append("%s失败。" % context)


func _cleanup_save_file() -> void:
	var absolute_path := ProjectSettings.globalize_path(SAVE_PATH)
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(absolute_path)


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
