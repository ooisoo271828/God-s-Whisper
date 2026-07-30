extends RefCounted

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(4404)
	if not errors.is_empty():
		return ["M4.4会话初始化失败：%s" % " | ".join(errors)]
	var initial_count := _territory_count(session)
	var controller: RefCounted = RUN_CONTROLLER_SCRIPT.new(session)
	for month_index: int in range(40):
		var results: Array[CommandExecutionResult] = controller.run_to_next_month_boundary()
		if results.is_empty() or not results[-1].is_accepted():
			failures.append("M4.4第%d个月推进失败。" % month_index)
			return failures
	var final_count := _territory_count(session)
	_expect_true(failures, final_count > initial_count, "默认世界必须通过真实任务链产生新增领地。")
	_expect_true(failures, final_count <= 25, "世界领地占用不得超过40%。")
	for organization: RefCounted in session.get_organization_summaries():
		_expect_true(failures, organization.territory_count <= 10, "单宗门领地不得超过10格。")
	var found_claim := false
	for entry: Dictionary in session.get_world_event_feed(1000).entries:
		if StringName(entry.get("event_type", "")) == &"territory_claimed":
			found_claim = true
			break
	_expect_true(failures, found_claim, "真实占领必须留下territory_claimed领域事件。")
	return failures


func _territory_count(session: SimulationSession) -> int:
	var result := 0
	for organization: RefCounted in session.get_organization_summaries():
		result += organization.territory_count
	return result


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)
