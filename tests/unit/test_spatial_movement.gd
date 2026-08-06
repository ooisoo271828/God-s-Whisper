extends RefCounted

## 6B.4 集成测试：逐段八向移动、在途亚格权威位置、到达锚定。
const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")

func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		return ["6B.4 配置加载失败：%s" % " | ".join(config_result.errors)]
	var calendar := CalendarService.new()
	var cal_errors := calendar.load_default_tables()
	if not cal_errors.is_empty():
		return ["6B.4 历法加载失败：%s" % " | ".join(cal_errors)]
	var world := WorldState.new()
	world.initialize(2404, config_result.catalog.data_version, config_result.catalog.manifest_hash)
	var berr: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, config_result.catalog)
	if not berr.is_empty():
		return ["6B.4 建局失败：%s" % " | ".join(berr)]
	var orchestrator := ORCHESTRATOR_SCRIPT.new(world, calendar, config_result.catalog)
	_run_month(failures, orchestrator, "首月")

	# 选一个正在移动的人物
	var mover: Variant = null
	var move_job: Variant = null
	for cid: int in world.characters.get_runtime_ids():
		var c: Variant = world.characters.get_character(cid)
		if c.life_state != &"alive":
			continue
		var fj: Variant = _foreground_job(c)
		if fj != null and fj.job_type == &"move" and fj.status == &"running":
			mover = c
			move_job = fj
			break
	if mover == null:
		failures.append("首月后应至少存在一个运行中的移动 Job 用于验证 6B.4。")
		return failures

	var seen_rid: int = move_job.target_location_runtime_id

	# 1) 工作量必须由亚格路径耗时派生（6 日/亚格，对角 √2）
	var origin_sub := Vector2i(move_job.travel_start_x, move_job.travel_start_y)
	var goal_sub := Vector2i(move_job.travel_goal_x, move_job.travel_goal_y)
	_check(failures, origin_sub != goal_sub, "移动 Job 起止亚格应不同。")
	var path := SGS.find_path(origin_sub, goal_sub)
	_check(failures, not path.is_empty(), "移动 Job 应能在 40×40 网格上规划路径。")
	var expected_workload := maxi(1, ceili(SGS.path_days(path) * 1440.0))
	_check(failures, move_job.workload == expected_workload,
		"移动工作量应等于亚格路径耗时（实际=%d 期望=%d）。" % [move_job.workload, expected_workload])

	# 2) 逐段推进：在途亚格必须位于路径上，且至少经历一个中间亚格
	var move_job_rid: int = move_job.runtime_id
	var seen: Array[Vector2i] = []
	seen.append(Vector2i(mover.subgrid_x, mover.subgrid_y))
	var safety := 0
	while safety < 24:
		var mjob: Variant = _job_by_id(mover, move_job_rid)
		if mjob == null or mjob.status == &"succeeded":
			break
		safety += 1
		_run_month(failures, orchestrator, "移动月%d" % safety)
		var cur := Vector2i(mover.subgrid_x, mover.subgrid_y)
		_check(failures, path.has(cur) or cur == goal_sub,
			"在途亚格 %s 必须位于规划路径上或已抵达终点。" % str(cur))
		if seen.is_empty() or seen[-1] != cur:
			seen.append(cur)
	var final_job: Variant = _job_by_id(mover, move_job_rid)
	_check(failures, final_job != null and final_job.status == &"succeeded", "移动 Job 应在有限月份内完成。")
	_check(failures, seen.size() >= 2, "逐段移动应至少经过 2 个不同亚格（实际=%d）。" % seen.size())

	# 3) 到达锚定：地点切换且亚格坐标等于目标地点亚格
	var arrived_rid: int = move_job.target_location_runtime_id if move_job != null else seen_rid
	var target_loc: Variant = world.map_state.get_location(arrived_rid)
	_check(failures, mover.location_runtime_id == arrived_rid, "到达后人物应位于目标地点。")
	_check(failures, Vector2i(mover.subgrid_x, mover.subgrid_y) == Vector2i(target_loc.subgrid_x, target_loc.subgrid_y),
		"到达后亚格坐标应等于目标地点亚格。")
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
	var fid: int = character.decision_state.foreground_job_runtime_id
	for job: Variant in character.decision_state.jobs:
		if job.runtime_id == fid:
			return job
	return null


func _job_by_id(character: Variant, runtime_id: int) -> Variant:
	for job: Variant in character.decision_state.jobs:
		if job.runtime_id == runtime_id:
			return job
	return null


func _check(failures: Array[String], cond: bool, msg: String) -> void:
	if not cond:
		failures.append("6B.4 移动: " + msg)
