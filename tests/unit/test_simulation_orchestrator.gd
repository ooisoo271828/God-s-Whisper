extends RefCounted

const WORLD_BOOTSTRAP_SERVICE_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const SIMULATION_ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")

class TestContext extends RefCounted:
	var catalog
	var world
	var calendar
	var orchestrator

class FailingPhaseSystem extends RefCounted:
	func execute(_world_state: WorldState) -> Array[String]:
		return ["forced_failure"]


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_six_phase_month(failures)
	_test_phase_failure_pauses(failures)
	_test_orchestration_hash_determinism(failures)
	return failures


func _test_six_phase_month(failures: Array[String]) -> void:
	var context := _new_context(failures, 42)
	if context == null:
		return
	var start_result: CommandExecutionResult = context.orchestrator.start_month()
	if not start_result.is_accepted():
		failures.append("首次start_month应被接受。")
		return
	_expect_event_types(failures, start_result.events, [&"month_started"], "开始月份")
	var target_tick: int = context.world.flow_state.next_month_sim_tick
	var actual_phase_ids: Array[String] = []
	for phase_index: int in range(6):
		var phase_result: CommandExecutionResult = context.orchestrator.run_next_phase()
		if not phase_result.is_accepted():
			failures.append("第%d阶段命令应被接受。" % phase_index)
			return
		actual_phase_ids.append(String(phase_result.events[0].structured_payload["phase_id"]))
		if phase_index == 0:
			_expect_event_types(failures, phase_result.events, [
				&"simulation_phase_started",
				&"territory_production_settled", &"territory_production_settled", &"territory_production_settled", &"territory_production_settled",
				&"organization_issue_created", &"organization_decision_drafted", &"simulation_phase_completed",
			], "宗门规划阶段")
		elif phase_index == 1:
			_expect_event_types(failures, phase_result.events, [
				&"simulation_phase_started", &"character_planning_batch_evaluated", &"simulation_phase_completed",
			], "人物规划阶段")
		elif phase_index == 2:
			_expect_event_types(failures, phase_result.events, [
				&"simulation_phase_started", &"character_jobs_batch_updated", &"simulation_phase_completed",
			], "Job调度阶段")
		elif phase_index < 5:
			_expect_event_types(failures, phase_result.events, [
				&"simulation_phase_started", &"simulation_phase_completed",
			], "普通阶段%d" % phase_index)
		else:
			_expect_event_types(failures, phase_result.events, [
				&"simulation_phase_started", &"simulation_phase_completed", &"time_advanced",
				&"month_completed", &"simulation_paused_at_month_end",
			], "最后阶段")
	_expect_equal(failures, actual_phase_ids, [
		"organization_planning", "character_planning", "job_scheduling",
		"interaction_resolution", "cognition_update", "history",
	], "六阶段必须严格按固定顺序执行。")
	_expect_equal(failures, context.world.absolute_sim_tick, target_tick, "六阶段完成后应精确推进到锁定月界。")
	_expect_equal(failures, context.world.flow_state.month_index, 1, "完成首月后月份索引应递增。")
	_expect_equal(failures, context.world.flow_state.status, &"paused_at_month_end", "月末必须显式暂停。")
	var rejected: CommandExecutionResult = context.orchestrator.run_next_phase()
	if rejected.is_accepted():
		failures.append("月末暂停时不得自动或重复执行阶段。")
	var next_start: CommandExecutionResult = context.orchestrator.start_month()
	if not next_start.is_accepted():
		failures.append("显式命令应能从月末暂停开始下一个月。")


func _test_phase_failure_pauses(failures: Array[String]) -> void:
	var context := _new_context(failures, 7)
	if context == null:
		return
	context.orchestrator.start_month()
	context.orchestrator.replace_phase_system_for_testing(0, FailingPhaseSystem.new())
	var result: CommandExecutionResult = context.orchestrator.run_next_phase()
	if not result.is_accepted():
		failures.append("阶段系统失败发生在合法命令执行期间，命令本身应被接受。")
	_expect_event_types(failures, result.events, [
		&"simulation_phase_started", &"simulation_phase_failed",
	], "失败阶段")
	_expect_equal(failures, context.world.flow_state.status, &"error_paused", "阶段失败必须立即错误暂停。")
	_expect_equal(failures, context.world.flow_state.phase_index, 0, "失败阶段不得被跳过。")
	_expect_equal(failures, context.world.absolute_sim_tick, 0, "失败阶段不得推进到月界。")
	if context.orchestrator.run_next_phase().is_accepted():
		failures.append("错误暂停后不得继续执行后续阶段。")


func _test_orchestration_hash_determinism(failures: Array[String]) -> void:
	var first := _new_context(failures, 99)
	var second := _new_context(failures, 99)
	if first == null or second == null:
		return
	for context: TestContext in [first, second]:
		context.orchestrator.start_month()
		for _phase_index: int in range(6):
			context.orchestrator.run_next_phase()
	var first_hash: String = StateHashService.new().calculate(first.world, first.catalog)
	var second_hash: String = StateHashService.new().calculate(second.world, second.catalog)
	_expect_equal(failures, first_hash, second_hash, "相同输入执行完整月份后应得到相同状态哈希。")


func _new_context(failures: Array[String], seed: int) -> TestContext:
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		failures.append("编排测试加载配置失败：%s" % " | ".join(config_result.errors))
		return null
	var context := TestContext.new()
	context.catalog = config_result.catalog
	context.calendar = CalendarService.new()
	var calendar_errors: Array[String] = context.calendar.load_tables(
		context.catalog.get_file_path(&"calendar_years"),
		context.catalog.get_file_path(&"calendar_months")
	)
	if not calendar_errors.is_empty():
		failures.append("编排测试加载历法失败：%s" % " | ".join(calendar_errors))
		return null
	context.world = WorldState.new()
	context.world.initialize(seed, context.catalog.data_version, context.catalog.manifest_hash)
	var bootstrap_errors: Array[String] = WORLD_BOOTSTRAP_SERVICE_SCRIPT.new().bootstrap(context.world, context.catalog)
	if not bootstrap_errors.is_empty():
		failures.append("编排测试建局失败：%s" % " | ".join(bootstrap_errors))
		return null
	context.orchestrator = SIMULATION_ORCHESTRATOR_SCRIPT.new(context.world, context.calendar, context.catalog)
	return context


func _expect_event_types(failures: Array[String], events: Array[DomainEvent], expected: Array[StringName], context: String) -> void:
	var actual: Array[StringName] = []
	for event: DomainEvent in events:
		actual.append(event.event_type)
	_expect_equal(failures, actual, expected, "%s事件顺序错误。" % context)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
