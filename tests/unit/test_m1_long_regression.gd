extends RefCounted

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const REGRESSION_SEED: int = 271828
const TARGET_YEAR_COUNT: int = 10
const PHASES_PER_MONTH: int = 6
const EVENTS_PER_MONTH: int = 18
const INITIAL_EVENT_COUNT: int = 2
const ONE_TIME_M3_DOMAIN_EVENT_COUNT: int = 9
const EXPECTED_NEXT_RUNTIME_ID: int = 9541
const EXPECTED_STATE_HASH: String = "77dba2ae94e768d09e4f77bbe8447d8eef0defacb915da9fbf5cc8dc722ea7d9"


func run() -> Array[String]:
	var failures: Array[String] = []
	var calendar := CalendarService.new()
	var calendar_errors := calendar.load_default_tables()
	if not calendar_errors.is_empty():
		return ["长期回归历法加载失败：%s" % " | ".join(calendar_errors)]
	var target_month_count: int = calendar.get_month_count_before_year(TARGET_YEAR_COUNT)
	if target_month_count <= 120:
		failures.append("前10个真实农历年必须实际包含闰月，月份数应大于120。")
	var slow_result := _run_years(failures, REGRESSION_SEED, &"slow", 1.0, target_month_count)
	var instant_result := _run_years(failures, REGRESSION_SEED, &"instant", 0.0, target_month_count)
	if slow_result.is_empty() or instant_result.is_empty():
		return failures
	_expect_equal(failures, slow_result["state_hash"], instant_result["state_hash"], "相同种子不同显示速度运行10年后哈希必须一致。")
	_expect_equal(failures, slow_result["event_count"], instant_result["event_count"], "不同显示速度的事件数必须一致。")
	_expect_equal(failures, slow_result["next_runtime_id"], instant_result["next_runtime_id"], "不同显示速度的运行ID进度必须一致。")
	print("M1_LONG_REGRESSION seed=%d years=%d months=%d phases=%d events=%d final_tick=%d next_runtime_id=%d hash=%s" % [
		REGRESSION_SEED, TARGET_YEAR_COUNT, target_month_count,
		target_month_count * PHASES_PER_MONTH, slow_result["event_count"],
		slow_result["final_tick"], slow_result["next_runtime_id"], slow_result["state_hash"],
	])
	return failures


func _run_years(failures: Array[String], seed: int, speed: StringName, delta_seconds: float, target_month_count: int) -> Dictionary:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(seed)
	if not errors.is_empty():
		failures.append("长期回归会话初始化失败：%s" % " | ".join(errors))
		return {}
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(speed) or not controller.run_continuously():
		failures.append("长期回归无法以速度%s启动。" % speed)
		return {}
	var update_count: int = target_month_count * PHASES_PER_MONTH
	for update_index: int in range(update_count):
		if not controller.update(delta_seconds):
			failures.append("速度%s在第%d次调度时未执行阶段。" % [speed, update_index])
			return {}
	controller.pause()
	var flow := session.get_flow_control_state()
	var overview := session.get_world_overview()
	var expected_event_count: int = INITIAL_EVENT_COUNT + target_month_count * EVENTS_PER_MONTH + ONE_TIME_M3_DOMAIN_EVENT_COUNT
	_expect_equal(failures, flow.get("month_index"), target_month_count, "长期回归应完成真实月份总数。")
	_expect_equal(failures, flow.get("status"), &"paused_at_month_end", "长期回归必须停在月末暂停点。")
	_expect_equal(failures, overview.calendar_date.year_index, TARGET_YEAR_COUNT, "10年回归应到达第11个模板年起点。")
	_expect_equal(failures, overview.calendar_date.lunar_month, 1, "10年回归应停在正月初一。")
	_expect_equal(failures, overview.calendar_date.lunar_day, 1, "10年回归应停在月初第一日。")
	_expect_equal(failures, overview.event_count, expected_event_count, "长期事件数应保持每月固定线性增长，并包含宗门议题、决议及任务完整闭环事件。")
	_expect_equal(failures, overview.next_runtime_id, EXPECTED_NEXT_RUNTIME_ID, "长期运行ID应匹配已确认的滚动计划与 Job 生命周期基线。")
	_expect_equal(failures, overview.state_hash, EXPECTED_STATE_HASH, "长期世界状态应匹配已确认的确定性基线。")
	var last_month: RefCounted = session.get_month_summary(target_month_count - 1)
	_expect_equal(failures, last_month.phase_results.size(), PHASES_PER_MONTH, "最后一个月也必须完整执行六阶段。")
	_expect_equal(failures, last_month.error_count, 0, "10年长期回归不得产生流程错误。")
	for summary: RefCounted in session.get_character_summaries():
		var detail: RefCounted = session.get_character_detail(summary.runtime_id)
		_expect_equal(failures, _issue_type_count(detail.issues, &"issue_no_valid_plan"), 1, "%s十年运行后只能保留一个可复用的缺计划议题对象。" % summary.display_name)
	return {
		"event_count": overview.event_count,
		"final_tick": overview.absolute_sim_tick,
		"next_runtime_id": overview.next_runtime_id,
		"state_hash": overview.state_hash,
	}


func _issue_type_count(issues: Array[Dictionary], issue_type_id: StringName) -> int:
	var result := 0
	for issue: Dictionary in issues:
		if StringName(issue["issue_type_id"]) == issue_type_id:
			result += 1
	return result


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
