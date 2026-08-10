extends RefCounted

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(2901)
	if not errors.is_empty():
		return ["观察信息窗测试初始化失败：%s" % " | ".join(errors)]
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	for month_index: int in range(5):
		var results: Array[CommandExecutionResult] = controller.run_to_next_month_boundary()
		if results.is_empty() or not results[-1].is_accepted():
			failures.append("观察信息窗样本第%d个月推进失败。" % month_index)
			return failures
	_test_world_feed(failures, session)
	_test_character_history(failures, session)
	_test_snapshots_are_isolated(failures, session)
	return failures


func _test_world_feed(failures: Array[String], session: SimulationSession) -> void:
	var feed: RefCounted = session.get_world_event_feed(3)
	_expect_equal(failures, feed.requested_months, 3, "世界要闻应保留请求的N月范围。")
	_expect_true(failures, not feed.entries.is_empty(), "运行五个月后世界要闻不应为空。")
	var has_focus_significant := false
	for index: int in range(feed.entries.size()):
		var entry: Dictionary = feed.entries[index]
		_expect_true(failures, int(entry["sim_tick"]) >= feed.cutoff_sim_tick, "世界要闻不得包含范围外行为。")
		# 世界要闻语义（2026-08-10 选B修正）：routine/general 行为不进入世界要闻。
		_expect_true(failures, StringName(entry["importance"]) != &"general", "一般行为不得进入世界要闻（选B语义）。")
		if not bool(entry["is_focus_character"]):
			_expect_true(failures, StringName(entry["importance"]) in [&"important", &"critical"], "非重点角色只能以重要或关键行为进入世界要闻。")
		if bool(entry["is_focus_character"]):
			has_focus_significant = true
		if index > 0:
			_expect_true(failures, int(feed.entries[index - 1]["sim_tick"]) >= int(entry["sim_tick"]), "世界要闻必须按时间倒序。")
	_expect_true(failures, has_focus_significant, "世界要闻应包含重点角色的显著行为。")
	_expect_equal(failures, session.get_world_event_feed(0).requested_months, 1, "世界要闻N月范围下限应钳制为1。")
	_expect_equal(failures, session.get_world_event_feed(999).requested_months, 120, "世界要闻N月范围上限应钳制为120。")


func _test_character_history(failures: Array[String], session: SimulationSession) -> void:
	var selected: RefCounted = null
	var history: RefCounted = null
	for summary: RefCounted in session.get_character_summaries():
		var candidate: RefCounted = session.get_character_activity_history(summary.runtime_id, 5)
		if candidate != null and not candidate.entries.is_empty():
			selected = summary
			history = candidate
			break
	_expect_true(failures, selected != null and history != null, "至少应有一名人物产生可查询的五个月行动履历。")
	if history == null:
		return
	_expect_equal(failures, history.character_runtime_id, selected.runtime_id, "人物履历应绑定当前选中人物。")
	for entry: Dictionary in history.entries:
		_expect_equal(failures, int(entry["actor_runtime_id"]), selected.runtime_id, "人物履历不得混入其他人物行为。")
		_expect_true(failures, entry.has("calendar_display") and entry.has("description") and entry.has("status_display"), "人物履历条目应包含日期、上下文和中文状态。")
	_expect_equal(failures, session.get_character_activity_history(999999, 12), null, "未知人物的行动履历应返回null。")


func _test_snapshots_are_isolated(failures: Array[String], session: SimulationSession) -> void:
	var before_hash := session.calculate_state_hash()
	var feed: RefCounted = session.get_world_event_feed(12)
	if not feed.entries.is_empty():
		feed.entries[0]["title"] = "被篡改的世界要闻"
		feed.entries.clear()
	var fresh: RefCounted = session.get_world_event_feed(12)
	_expect_true(failures, not fresh.entries.is_empty(), "修改世界要闻快照不得清空权威行为历史。")
	_expect_equal(failures, session.calculate_state_hash(), before_hash, "修改两个信息窗快照不得改变权威状态哈希。")


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
