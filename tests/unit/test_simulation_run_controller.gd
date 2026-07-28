extends RefCounted

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_single_step_and_next_moment(failures)
	_test_pause_and_reset(failures)
	_test_speed_independent_continuous_run(failures)
	return failures


func _test_single_step_and_next_moment(failures: Array[String]) -> void:
	var session := _new_session(failures, 101)
	if session == null:
		return
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	_expect_equal(failures, controller.get_next_key_moment().get("kind"), &"month_start", "新世界下一关键时刻应为显式开月。")
	var results: Array[CommandExecutionResult] = controller.step_one_phase()
	_expect_equal(failures, results.size(), 2, "首次单步应包含开月和一个阶段命令。")
	for result: CommandExecutionResult in results:
		if not result.is_accepted():
			failures.append("首次单步中的命令均应被接受。")
	var flow := session.get_flow_control_state()
	_expect_equal(failures, flow.get("status"), &"in_month", "单步后月份应保持运行中。")
	_expect_equal(failures, flow.get("phase_index"), 1, "单步应恰好完成一个阶段。")
	_expect_equal(failures, flow.get("phase_id"), &"character_planning", "下一关键阶段应为人物规划。")
	_expect_equal(failures, controller.get_next_key_moment().get("kind"), &"phase", "月内下一关键时刻应为阶段。")


func _test_pause_and_reset(failures: Array[String]) -> void:
	var session := _new_session(failures, 202)
	if session == null:
		return
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	var initial_hash: String = session.calculate_state_hash()
	if not controller.set_display_speed(&"slow"):
		failures.append("控制器应接受slow显示速度。")
	_expect_equal(failures, session.calculate_state_hash(), initial_hash, "显示速度属于非权威状态，不得改变哈希。")
	if not controller.run_continuously():
		failures.append("已初始化会话应能开始连续运行。")
	if controller.update(0.5):
		failures.append("slow速度累计不足一秒时不应执行阶段。")
	if not controller.update(0.5):
		failures.append("slow速度累计一秒时应执行一个阶段。")
	controller.pause()
	var paused_hash: String = session.calculate_state_hash()
	if controller.update(100.0):
		failures.append("人工暂停后不得继续执行阶段。")
	_expect_equal(failures, session.calculate_state_hash(), paused_hash, "暂停后的现实时间不得改变权威状态。")
	var reset_errors: Array[String] = controller.reset_same_seed()
	if not reset_errors.is_empty():
		failures.append("同种子重置应成功：%s" % " | ".join(reset_errors))
	_expect_equal(failures, session.calculate_state_hash(), initial_hash, "同种子重置应恢复初始哈希。")


func _test_speed_independent_continuous_run(failures: Array[String]) -> void:
	var slow_session := _new_session(failures, 303)
	var instant_session := _new_session(failures, 303)
	if slow_session == null or instant_session == null:
		return
	var slow := RUN_CONTROLLER_SCRIPT.new(slow_session)
	var instant := RUN_CONTROLLER_SCRIPT.new(instant_session)
	slow.set_display_speed(&"slow")
	instant.set_display_speed(&"instant")
	slow.run_continuously()
	instant.run_continuously()
	_run_until_month(failures, slow, slow_session, 2, 1.0)
	_run_until_month(failures, instant, instant_session, 2, 0.0)
	slow.pause()
	instant.pause()
	_expect_equal(failures, slow_session.get_flow_control_state().get("month_index"), 2, "slow连续运行应完成两个月。")
	_expect_equal(failures, instant_session.get_flow_control_state().get("month_index"), 2, "instant连续运行应完成两个月。")
	_expect_equal(failures, slow_session.calculate_state_hash(), instant_session.calculate_state_hash(), "显示速度不同但月份数相同时权威哈希必须一致。")


func _run_until_month(failures: Array[String], controller: Variant, session: SimulationSession, target_month: int, delta: float) -> void:
	var safety_count: int = 0
	while int(session.get_flow_control_state().get("month_index", 0)) < target_month and safety_count < 32:
		safety_count += 1
		controller.update(delta)
	if safety_count >= 32:
		failures.append("连续运行未在安全步数内到达月份%d。" % target_month)


func _new_session(failures: Array[String], seed: int) -> SimulationSession:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(seed)
	if not errors.is_empty():
		failures.append("运行控制测试初始化失败：%s" % " | ".join(errors))
		return null
	return session


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
