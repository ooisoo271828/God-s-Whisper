extends RefCounted

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(271828)
	if not errors.is_empty():
		return ["M3.9健康审计初始化失败：%s" % " | ".join(errors)]
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	controller.set_display_speed(&"instant")
	controller.run_continuously()
	for _phase: int in range(24 * 6):
		if not controller.update(0.0):
			failures.append("M3.9健康审计样本阶段推进失败。")
			return failures
	controller.pause()
	var before_hash := session.calculate_state_hash()
	var report: Dictionary = session.get_simulation_health_report(24)
	_expect_equal(failures, report.get("schema_version"), "simulation-health-v1", "健康报告必须声明稳定schema。")
	_expect_equal(failures, report.get("observed_months"), 24, "健康报告应覆盖完整24个月。")
	_expect_equal(failures, report.get("state_hash"), before_hash, "健康报告应记录审计前权威哈希。")
	_expect_equal(failures, session.calculate_state_hash(), before_hash, "健康审计不得改变权威状态或随机流。")
	var metrics: Dictionary = report.get("metrics", {})
	_expect_equal(failures, metrics.get("character_count"), 40, "健康报告应覆盖全部人物。")
	_expect_equal(failures, metrics.get("organization_count"), 4, "健康报告应覆盖全部宗门。")
	_expect_true(failures, metrics.has("single_action_character_count"), "健康报告必须统计单一行为人物。")
	_expect_true(failures, metrics.has("feed_repetition_ratio"), "健康报告必须统计世界要闻重复率。")
	_expect_true(failures, metrics.has("long_organization_task_count"), "健康报告必须统计超长宗门任务。")
	_expect_true(failures, (report.get("failures", []) as Array).is_empty(), "默认种子24个月健康审计不得存在硬失败：%s" % " | ".join(report.get("failures", [])))
	_expect_equal(failures, metrics.get("single_action_character_count"), 0, "默认种子24个月内不得有人物永久锁死于单一行为类型。")
	_expect_true(failures, float(metrics.get("feed_repetition_ratio", 1.0)) <= 0.15, "默认世界要闻重复指纹占比不得超过15%。")
	_expect_equal(failures, metrics.get("long_organization_task_count"), 0, "默认宗门任务不得达到24个月超长门槛。")
	return failures


func _expect_true(failures: Array[String], actual: bool, message: String) -> void:
	if not actual:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
