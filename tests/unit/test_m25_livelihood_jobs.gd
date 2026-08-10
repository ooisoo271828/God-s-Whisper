extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		return ["M2.5生计测试配置加载失败：%s" % " | ".join(config_result.errors)]
	var calendar := CalendarService.new()
	var calendar_errors := calendar.load_default_tables()
	if not calendar_errors.is_empty():
		return ["M2.5生计测试历法加载失败：%s" % " | ".join(calendar_errors)]
	var world := WorldState.new()
	world.initialize(2505, config_result.catalog.data_version, config_result.catalog.manifest_hash)
	var bootstrap_errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, config_result.catalog)
	if not bootstrap_errors.is_empty():
		return ["M2.5生计测试建局失败：%s" % " | ".join(bootstrap_errors)]
	var jiang: Variant = world.characters.get_character_by_definition_id(&"character_jiang_hanting")
	var fallback_character: Variant = world.characters.get_character_by_definition_id(&"character_bai_xiaoman")
	var isolated_location: Variant = world.map_state.get_location_by_definition_id(&"location_burning_wind_platform")
	_expect_true(failures, world.characters.get_runtime_ids_at_location(isolated_location.runtime_id).is_empty(), "保底行为样本地点初始应无人。")
	fallback_character.decision_state.long_term_goals[0].goal_type_definition_id = &"goal_type_support_juniors"
	_expect_true(failures, world.move_character(fallback_character.runtime_id, isolated_location.runtime_id), "独立关系目标样本应能移到无人地点以显式触发无社交对象保底。")
	# 掉落池经济：采集成功率由境界 vs 节点 tier 决定。江寒汀原为筑基（rank3），在 A 级资源点（tier3）仅 65% 成功率，
	# 生计闭环测试须稳定达标，故测试内提为紫府（rank4 > tier3 → 85% 成功率）。
	# 单次 A 级采集产出 30~45 仙稻，故测试内目标缓冲调低至 30，保证单次采集即可闭环（采集属 1:1:1 中重复性低频行为）。
	jiang.realm_definition_id = &"realm_zifu"
	jiang.livelihood_state.target_resource_units = 30
	# Pkg-0 评分内核：槽内选择由人格/轴线 + 槽 gap 驱动。江寒汀原为 seek_freedom 轴线
	# （G4 探索权重 3.0），且场景人物修为进度约 75%（G1 gap 仅 0.25）——新内核下他会去探索
	# 而非采集。本测试验证"资源生计闭环"，故测试内固定为 self_ascension 轴线 + 修为进度清零
	# （G1 gap 拉满 → G1 主导 → 资源获取类行为胜出），保证闭环路径可复现。
	jiang.decision_state.life_axis_definition_id = &"life_axis_self_ascension"
	jiang.cultivation_state.progress_to_next_realm = 0
	# G2 硬地板寿命线（剩余≤20% → EMERGENCY）：江寒汀是场景高龄角色，处于寿命临界，
	# 一旦受伤（采集 15% 失败率）就会被 recover_health(1000) 永久接管，资源闭环无法验证。
	# 本测试只验证生计闭环，故夹具补足健康寿命余量。
	jiang.cultivation_state.remaining_lifespan_sim_ticks = 300 * 365 * 1440
	var resource_site_runtime_id: int = jiang.location_runtime_id
	var anchor_runtime_id := 0
	for route_runtime_id: int in world.map_state.get_location(resource_site_runtime_id).route_runtime_ids:
		var route: Variant = world.map_state.get_route(route_runtime_id)
		anchor_runtime_id = route.to_location_runtime_id if route.from_location_runtime_id == resource_site_runtime_id else route.from_location_runtime_id
		break
	_expect_true(failures, world.move_character(jiang.runtime_id, anchor_runtime_id), "资源闭环样本应能移动到已知资源点相邻锚点。")
	jiang.cultivation_state.immortal_rice_units = 0
	var orchestrator := ORCHESTRATOR_SCRIPT.new(world, calendar, config_result.catalog)

	_run_month(failures, orchestrator, "资源识别月")
	var first_job: Variant = _foreground_job(jiang)
	_expect_equal(failures, first_job.job_type, &"move", "资源不足且已知资源地点时应先创建前往资源点的移动 Job。")
	_expect_equal(failures, first_job.target_location_runtime_id, resource_site_runtime_id, "资源移动 Job 应指向已知资源地点。")
	_expect_true(failures, _has_job_type(world, &"socialize"), "关系目标人物应产生基础社交 Job。")
	_expect_true(failures, _has_job_type(world, &"information"), "知识目标或生存目标人物应产生打听消息/整理行为 Job。")
	_expect_true(failures, _has_job_type(world, &"gather_resource") or _has_job_type(world, &"information"), "生存目标应产生真实行为 Job（采集或打听）。")
	_expect_true(failures, _has_visible_fallback(world), "没有普通执行目标时应生成带稳定原因码的可见保底 Job。")

	_run_month(failures, orchestrator, "抵达资源点月")
	_expect_equal(failures, jiang.location_runtime_id, resource_site_runtime_id, "资源移动完成后应抵达资源地点。")
	_run_month(failures, orchestrator, "资源采集安排月")
	_expect_equal(failures, _foreground_job(jiang).job_type, &"gather_resource", "抵达资源地点后应安排资源获取 Job。")
	_run_month(failures, orchestrator, "资源采集完成月")
	_expect_true(failures, jiang.cultivation_state.immortal_rice_units >= jiang.livelihood_state.target_resource_units, "资源获取完成后应达到基础储备目标。")
	_expect_true(failures, jiang.livelihood_state.total_resource_units_gathered > 0, "资源获取结果必须进入权威累计状态。")
	var resource_issue: Variant = _find_issue(jiang.decision_state.issues, &"issue_resource_bottleneck")
	_expect_equal(failures, resource_issue.status, &"resolved", "达到资源目标后应关闭资源瓶颈议题。")
	_run_month(failures, orchestrator, "返回发展计划月")
	_expect_true(failures, world.characters.validate_references(world.map_state, world.organizations).is_empty(), "M2.5行为后人物引用与状态必须闭合。")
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
	for job: Variant in character.decision_state.jobs:
		if job.runtime_id == character.decision_state.foreground_job_runtime_id:
			return job
	return null


func _has_job_type(world: WorldState, job_type: StringName) -> bool:
	for runtime_id: int in world.characters.get_runtime_ids():
		for job: Variant in world.characters.get_character(runtime_id).decision_state.jobs:
			if job.job_type == job_type:
				return true
	return false


func _has_visible_fallback(world: WorldState) -> bool:
	for runtime_id: int in world.characters.get_runtime_ids():
		for job: Variant in world.characters.get_character(runtime_id).decision_state.jobs:
			if job.is_fallback and not job.fallback_reason_code.is_empty():
				return true
	return false


func _find_issue(issues: Array, issue_type_id: StringName) -> Variant:
	for issue: Variant in issues:
		if issue.issue_type_id == issue_type_id:
			return issue
	return null


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
