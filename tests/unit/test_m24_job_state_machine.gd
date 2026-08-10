extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		return ["M2.4 Job测试配置加载失败：%s" % " | ".join(config_result.errors)]
	var calendar := CalendarService.new()
	var calendar_errors := calendar.load_default_tables()
	if not calendar_errors.is_empty():
		return ["M2.4 Job测试历法加载失败：%s" % " | ".join(calendar_errors)]
	var world := WorldState.new()
	world.initialize(2404, config_result.catalog.data_version, config_result.catalog.manifest_hash)
	var bootstrap_errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, config_result.catalog)
	if not bootstrap_errors.is_empty():
		return ["M2.4 Job测试建局失败：%s" % " | ".join(bootstrap_errors)]
	var orchestrator := ORCHESTRATOR_SCRIPT.new(world, calendar, config_result.catalog)
	_run_month(failures, orchestrator, "首月")

	var luo: Variant = world.characters.get_character_by_definition_id(&"character_luo_jingchen")
	var pei: Variant = world.characters.get_character_by_definition_id(&"character_pei_zhaochuan")
	var luo_job: Variant = _foreground_job(luo)
	var pei_job: Variant = _foreground_job(pei)
	# 移动者不绑定特定人物（历史先例）：规划层意愿随内容/数值调整而变化，
	# 本套件校验的是"移动 Job 状态机"，按运行ID序取首个真正选择移动的人物（排除本套件另有断言的洛/裴）。
	var mover: Variant = _find_mover(world, [luo.runtime_id, pei.runtime_id])
	if mover == null:
		failures.append("首月应至少有一名人物创建移动 Job，用于校验移动 Job 状态机。")
		return failures
	var mover_job: Variant = _foreground_job(mover)
	# 修炼者不绑定特定人物（与 mover 同原则）：Pkg-0 评分内核重构后，槽内选择由
	# 人格/轴线 + 槽 gap 驱动（不再 base_score 硬排），首月未必出现修炼 Job——
	# 故跨月寻觅（至多 12 个月），取首个真正创建修炼 Job 的人物校验修炼状态机。
	var cultivator: Variant = _find_cultivator(world, [pei.runtime_id, mover.runtime_id])
	var cultivator_search_months := 1
	while cultivator == null and cultivator_search_months < 12:
		_run_month(failures, orchestrator, "寻觅修炼月%d" % (cultivator_search_months + 1))
		cultivator_search_months += 1
		cultivator = _find_cultivator(world, [pei.runtime_id, mover.runtime_id])
	if cultivator == null:
		failures.append("数月内应至少有一名人物创建修炼 Job，用于校验修炼 Job 状态机。")
		return failures
	var cultivator_job: Variant = _foreground_job(cultivator)
	# 洛景尘不再绑定"必修炼"：1:1:1 调参把采集收益拉高后，谨慎者首月也可能先选
	# "前往已知资源点"（move Job）。这里只守通用契约——Job 创建当月不得预支未来时间。
	if luo_job != null:
		_expect_equal(failures, luo_job.progress, 0, "Job 创建当月不得提前消耗未来时间。")
	_expect_equal(failures, cultivator_job.job_type, &"cultivate", "选定修炼者应持有修炼 Job。")
	# 修炼已调整为 30 天（一个月完成），为验证跨月 Job 生命周期，将修炼 Job 延长为长耗时
	cultivator_job.workload = 180 * 1440
	_expect_equal(failures, mover_job.job_type, &"move", "选定移动者首月应持有移动 Job。")
	var cultivator_job_id: int = cultivator_job.runtime_id
	var mover_origin: int = mover.location_runtime_id
	var mover_origin_cell: int = mover.cell_runtime_id
	var mover_target: int = mover_job.target_location_runtime_id
	var mover_initial_known_route_count: int = mover.decision_state.cognition.known_route_runtime_ids.size()
	# 裴照川重伤中断逻辑：对其当前前台 Job 施加长耗时后致伤（不限 Job 类型——
	# Pkg-0 后首月前台 Job 由人格/轴线决定，中断机制本身与 Job 类型无关）。
	if pei_job == null:
		failures.append("裴照川首月应持有前台 Job，用于校验重伤中断逻辑。")
		return failures
	var pei_job_id: int = pei_job.runtime_id
	pei_job.workload = 180 * 1440
	pei.vital_state.health = 40
	pei.vital_state.injury_severity = 60
	pei.vital_state.state_version += 1

	_run_month(failures, orchestrator, "次月")
	cultivator_job = _job_by_id(cultivator, cultivator_job_id)
	_expect_equal(failures, cultivator_job.status, &"running", "普通月界不得中断长期修炼。")
	_expect_true(failures, cultivator_job.progress > 0 and cultivator_job.progress < cultivator_job.workload, "修炼 Job 应按真实已流逝月份累计部分进度。")
	_expect_equal(failures, cultivator.decision_state.foreground_job_runtime_id, cultivator_job_id, "跨月修炼必须保持同一 Job 运行ID。")
	var interrupted: Variant = _job_by_id(pei, pei_job_id)
	_expect_equal(failures, interrupted.status, &"interrupted", "重伤恢复计划应中断原修炼 Job。")
	_expect_true(failures, interrupted.progress > 0, "中断前必须先结算已经真实投入的修炼时间。")
	var recovery_job: Variant = _foreground_job(pei)
	_expect_equal(failures, recovery_job.job_type, &"recover", "重伤后应创建恢复 Job。")
	_expect_equal(failures, recovery_job.progress, 0, "恢复 Job 创建时不得倒填未来进度。")
	mover_job = _job_by_id(mover, mover_job.runtime_id)
	var movement_safety := 0
	while mover_job.status == &"running" and movement_safety < 6:
		movement_safety += 1
		_run_month(failures, orchestrator, "移动月%d" % movement_safety)
	_expect_equal(failures, mover_job.status, &"succeeded", "近邻移动 Job 应在有限月份内完成。")
	_assert_movement_indexes(failures, world, mover, mover_origin, mover_target)
	_expect_true(failures, mover.decision_state.cognition.known_route_runtime_ids.size() > mover_initial_known_route_count, "探索抵达后应认识现场相邻路线，不能只在入口之间往返。")
	var exploration_safety := 0
	while mover.cell_runtime_id == mover_origin_cell and exploration_safety < 8:
		exploration_safety += 1
		_run_month(failures, orchestrator, "跨格探索月%d" % exploration_safety)
	_expect_true(failures, mover.cell_runtime_id != mover_origin_cell, "探索人物应在有限月份内离开原地图格，而不是在格内入口往返。")

	var safety := 0
	while pei.vital_state.injury_severity > 0 and safety < 4:
		safety += 1
		_run_month(failures, orchestrator, "恢复月%d" % safety)
	_expect_equal(failures, pei.vital_state.injury_severity, 0, "恢复 Job 应在有限月份内清除伤势。")
	var injury_issue: Variant = _find_issue(pei.decision_state.issues, &"issue_injury_recovery")
	_expect_true(failures, injury_issue != null, "重伤应生成可追溯伤势议题。")
	if injury_issue != null:
		_expect_equal(failures, injury_issue.status, &"resolved", "恢复完成后伤势议题应关闭。")
		_expect_equal(failures, injury_issue.close_reason_code, &"recovery_completed", "伤势议题应记录恢复关闭原因。")
	_expect_true(failures, world.characters.validate_references(world.map_state, world.organizations).is_empty(), "Job 执行后人物、空间和规划引用必须继续闭合。")
	return failures


func _run_month(failures: Array[String], orchestrator: RefCounted, context: String) -> void:
	var start: CommandExecutionResult = orchestrator.start_month()
	if not start.is_accepted():
		failures.append("%s无法开始。" % context)
		return
	for phase_index: int in range(6):
		var result: CommandExecutionResult = orchestrator.run_next_phase()
		if not result.is_accepted():
			failures.append("%s第%d阶段失败。" % [context, phase_index])
			return


func _foreground_job(character: Variant) -> Variant:
	return _job_by_id(character, character.decision_state.foreground_job_runtime_id)


## 按运行ID升序取首个前台 Job 为移动的人物，保证选取结果确定；excluded 用于避开本套件另有断言的人物。
func _find_mover(world: WorldState, excluded_runtime_ids: Array[int]) -> Variant:
	for runtime_id: int in world.characters.get_runtime_ids():
		if excluded_runtime_ids.has(runtime_id):
			continue
		var character: Variant = world.characters.get_character(runtime_id)
		var job: Variant = _foreground_job(character)
		if job != null and job.job_type == &"move" and job.target_location_runtime_id > 0:
			return character
	return null


## 与 _find_mover 同理：取首个创建修炼 Job 的人物，用于校验修炼状态机。
func _find_cultivator(world: WorldState, excluded_runtime_ids: Array[int]) -> Variant:
	for runtime_id: int in world.characters.get_runtime_ids():
		if excluded_runtime_ids.has(runtime_id):
			continue
		var character: Variant = world.characters.get_character(runtime_id)
		var job: Variant = _foreground_job(character)
		if job != null and job.job_type == &"cultivate":
			return character
	return null


func _job_by_id(character: Variant, runtime_id: int) -> Variant:
	for job: Variant in character.decision_state.jobs:
		if job.runtime_id == runtime_id:
			return job
	return null


func _find_issue(issues: Array, issue_type_id: StringName) -> Variant:
	for issue: Variant in issues:
		if issue.issue_type_id == issue_type_id:
			return issue
	return null


func _assert_movement_indexes(
	failures: Array[String], world: WorldState, character: Variant, origin_location_runtime_id: int, target_location_runtime_id: int
) -> void:
	_expect_equal(failures, character.location_runtime_id, target_location_runtime_id, "移动完成后人物应位于目标地点。")
	_expect_true(failures, not world.map_state.get_location(origin_location_runtime_id).character_runtime_ids.has(character.runtime_id), "原地点人物索引应移除移动者。")
	_expect_true(failures, world.map_state.get_location(target_location_runtime_id).character_runtime_ids.has(character.runtime_id), "目标地点人物索引应加入移动者。")
	_expect_true(failures, world.characters.get_runtime_ids_at_location(target_location_runtime_id).has(character.runtime_id), "人物集合地点索引应同步目标地点。")


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
