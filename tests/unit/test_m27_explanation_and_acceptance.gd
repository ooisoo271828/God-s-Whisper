extends RefCounted

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const ACCEPTANCE_CATALOG_PATH: String = "res://tests/scenarios/m2_acceptance_catalog.json"


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_acceptance_catalog(failures)
	_test_explanation_snapshot(failures)
	return failures


func _test_acceptance_catalog(failures: Array[String]) -> void:
	var file := FileAccess.open(ACCEPTANCE_CATALOG_PATH, FileAccess.READ)
	if file == null:
		failures.append("M2.7应提供统一A—H验收场景目录。")
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary or not parsed.get("scenarios") is Array:
		failures.append("M2.7验收场景目录格式无效。")
		return
	var ids: Array[String] = []
	for raw_scenario: Variant in parsed["scenarios"]:
		var scenario: Dictionary = raw_scenario
		ids.append(String(scenario.get("id", "")))
		_expect_true(failures, not String(scenario.get("display_name", "")).is_empty(), "每个验收场景必须有显示名称。")
		_expect_true(failures, not String(scenario.get("evidence", "")).is_empty(), "每个验收场景必须声明可观察证据。")
		_expect_true(failures, ResourceLoader.exists(String(scenario.get("test_suite", ""))), "验收场景必须引用可加载的通用规则测试套件。")
	ids.sort()
	_expect_equal(failures, ids, ["A", "B", "C", "D", "E", "F", "G", "H"], "统一验收目录必须恰好覆盖A—H。")
	_expect_true(failures, ResourceLoader.exists("res://tests/m2_acceptance_runner.gd"), "M2.7应提供独立验收运行入口。")


func _test_explanation_snapshot(failures: Array[String]) -> void:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(2707)
	if not errors.is_empty():
		failures.append("M2.7解释快照初始化失败：%s" % " | ".join(errors))
		return
	RUN_CONTROLLER_SCRIPT.new(session).run_to_next_month_boundary()
	var detail: RefCounted = _detail_by_definition_id(session, &"character_pei_zhaochuan")
	if detail == null:
		failures.append("M2.7解释快照应能查询固定样本人物。")
		return
	_expect_true(failures, detail.last_strategy_planning.has("candidates"), "解释快照应保存合法候选与评分。")
	_expect_true(failures, detail.last_strategy_planning.has("rejected_candidates"), "解释快照应保存被拒候选及原因。")
	_expect_true(failures, not detail.foreground_job.is_empty(), "解释快照应包含当前前台Job。")
	if not detail.foreground_job.is_empty():
		_expect_true(failures, not String(detail.foreground_job.get("expected_completion_calendar_display", "")).is_empty(), "Job应解析预计完成的农历日期。")
		_expect_true(failures, detail.foreground_job.has("effective_speed") and detail.foreground_job.has("interrupt_policy"), "Job解释应包含速度和中断规则。")
	_expect_true(failures, not detail.issues.is_empty(), "解释快照应保留议题历史。")
	if not detail.issues.is_empty():
		var issue: Dictionary = detail.issues[0]
		_expect_true(failures, issue.has("source_kind") and issue.has("evidence"), "议题解释应包含来源和证据。")
		_expect_true(failures, not String(issue.get("first_seen_calendar_display", "")).is_empty(), "议题应解析首次出现的农历日期。")


func _detail_by_definition_id(session: SimulationSession, definition_id: StringName) -> RefCounted:
	for summary: RefCounted in session.get_character_summaries():
		if summary.definition_id == definition_id:
			return session.get_character_detail(summary.runtime_id)
	return null


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
