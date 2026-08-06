extends RefCounted

## 6B.4 / #18 移动局部修补：目标消失、目标漂移、正常路径不误伤。
## 测试档位 T1：一条正常路径（不产生任何状态变更）+ 两条关键异常路径。
const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const JOB_SCRIPT := preload("res://src/sim/state/characters/character_job_state.gd")
const SCHEDULER_SCRIPT := preload("res://src/sim/systems/phases/job_scheduler.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")

func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		return ["6B.4修补 配置加载失败：%s" % " | ".join(config_result.errors)]
	var world := WorldState.new()
	world.initialize(31415, config_result.catalog.data_version, config_result.catalog.manifest_hash)
	var berr: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, config_result.catalog)
	if not berr.is_empty():
		return ["6B.4修补 建局失败：%s" % " | ".join(berr)]
	var scheduler := SCHEDULER_SCRIPT.new(config_result.catalog)

	var character: Variant = _first_alive_character(world)
	if character == null:
		return ["6B.4修补 建局后应存在存活人物。"]
	var here: Variant = world.map_state.get_location(character.location_runtime_id)
	var elsewhere: Variant = _other_location(world, character.location_runtime_id)
	if here == null or elsewhere == null:
		return ["6B.4修补 需要至少两个地点用于构造移动。"]

	# --- 1) 正常路径：目标健在、坐标一致 → 修补必须完全无副作用 ---
	var ok_job: Variant = _make_move_job(world, character, elsewhere)
	var before := _job_fingerprint(ok_job)
	var can_move: bool = scheduler._repair_move_job(world, character, ok_job)
	_check(failures, can_move, "目标健在时移动应可继续推进。")
	_check(failures, _job_fingerprint(ok_job) == before,
		"正常路径下修补不得改动 Job（前=%s 后=%s）。" % [before, _job_fingerprint(ok_job)])
	_check(failures, ok_job.status == &"running", "正常路径下 Job 应保持 running。")

	# --- 2) 目标漂移：地点亚格坐标变化 → 就地重定目标并按当前位置重算 ---
	var drift_job: Variant = _make_move_job(world, character, elsewhere)
	# 人为把 Job 记录的目标亚格改成过期值，模拟地点迁移后 Job 未同步
	var real_goal := Vector2i(elsewhere.subgrid_x, elsewhere.subgrid_y)
	drift_job.travel_goal_x = (real_goal.x + 3) % SGS.SUBGRID_GRID
	drift_job.travel_goal_y = (real_goal.y + 3) % SGS.SUBGRID_GRID
	drift_job.progress = 100
	var drift_ok: bool = scheduler._repair_move_job(world, character, drift_job)
	_check(failures, drift_ok, "目标漂移应被就地修补而非终止。")
	_check(failures, Vector2i(drift_job.travel_goal_x, drift_job.travel_goal_y) == real_goal,
		"修补后目标亚格应回到地点权威坐标。")
	_check(failures, Vector2i(drift_job.travel_start_x, drift_job.travel_start_y) == Vector2i(character.subgrid_x, character.subgrid_y),
		"修补后起点应重置为人物当前在途亚格。")
	_check(failures, drift_job.progress == 0, "重定目标后进度应从 0 起算（已走路程体现在当前亚格上）。")
	_check(failures, drift_job.workload == SGS.travel_workload_minutes(
			Vector2i(drift_job.travel_start_x, drift_job.travel_start_y), real_goal),
		"重定目标后工作量应由亚格路径重算。")
	_check(failures, drift_job.result_code == &"movement_retargeted_to_moved_location",
		"重定目标应留下可解释的结果码（实际=%s）。" % String(drift_job.result_code))

	# --- 3) 目标消失：地点不存在 → 判失败并把人物亚格回锚到权威所在地 ---
	var gone_job: Variant = _make_move_job(world, character, elsewhere)
	gone_job.target_location_runtime_id = 999999
	character.subgrid_x = clampi(here.subgrid_x + 1, 0, SGS.SUBGRID_GRID - 1)  # 模拟停在半路
	character.decision_state.foreground_job_runtime_id = gone_job.runtime_id
	var gone_ok: bool = scheduler._repair_move_job(world, character, gone_job)
	_check(failures, not gone_ok, "目标地点消失时移动不得继续推进。")
	_check(failures, gone_job.status == &"failed", "目标地点消失时 Job 应判失败。")
	_check(failures, gone_job.result_code == &"movement_target_location_missing",
		"目标消失应留下可解释的结果码（实际=%s）。" % String(gone_job.result_code))
	_check(failures, Vector2i(character.subgrid_x, character.subgrid_y) == Vector2i(here.subgrid_x, here.subgrid_y),
		"移动失败后人物亚格必须回锚到其权威所在地点，不得停在半路。")
	_check(failures, character.decision_state.foreground_job_runtime_id == 0,
		"移动失败后应释放前台 Job 以便下轮重规划。")
	return failures


func _make_move_job(world: WorldState, character: Variant, target: Variant) -> Variant:
	var job := JOB_SCRIPT.new()
	job.runtime_id = world.allocate_runtime_id()
	job.job_type = &"move"
	job.status = &"running"
	job.origin_location_runtime_id = character.location_runtime_id
	job.target_location_runtime_id = target.runtime_id
	job.travel_start_x = character.subgrid_x
	job.travel_start_y = character.subgrid_y
	job.travel_goal_x = target.subgrid_x
	job.travel_goal_y = target.subgrid_y
	job.workload = SGS.travel_workload_minutes(
		Vector2i(job.travel_start_x, job.travel_start_y), Vector2i(job.travel_goal_x, job.travel_goal_y)
	)
	job.created_sim_tick = world.absolute_sim_tick
	job.started_sim_tick = world.absolute_sim_tick
	job.last_update_sim_tick = world.absolute_sim_tick
	return job


func _job_fingerprint(job: Variant) -> String:
	return "%d/%d/%d/%d/%d/%d/%s" % [
		job.travel_start_x, job.travel_start_y, job.travel_goal_x, job.travel_goal_y,
		job.workload, job.progress, String(job.result_code),
	]


func _first_alive_character(world: WorldState) -> Variant:
	for cid: int in world.characters.get_runtime_ids():
		var c: Variant = world.characters.get_character(cid)
		if c.life_state == &"alive":
			return c
	return null


func _other_location(world: WorldState, exclude_runtime_id: int) -> Variant:
	for entry: Dictionary in world.map_state.to_canonical_dict()["locations"]:
		var rid := int(entry["runtime_id"])
		if rid == exclude_runtime_id:
			continue
		var loc: Variant = world.map_state.get_location(rid)
		if loc != null and Vector2i(loc.subgrid_x, loc.subgrid_y) != Vector2i(0, 0):
			return loc
	return null


func _check(failures: Array[String], cond: bool, msg: String) -> void:
	if not cond:
		failures.append("6B.4修补: " + msg)
