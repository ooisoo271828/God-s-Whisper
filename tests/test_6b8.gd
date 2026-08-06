extends SceneTree

## 6B.8 长期健康度量运行器。
##
## 用法：
##   --script res://tests/test_6b8.gd                 # 默认：主种子 120 月（10 年）+ 多种子 24 月扫描
##   --script res://tests/test_6b8.gd -- months=360   # 30 年长跑
##   --script res://tests/test_6b8.gd -- months=120 sweep=0
##
## 判定：主种子长跑不得出现硬失败，且必须证明"关闭 AI 与玩家干预时世界仍能自治运转"
## （行为持续产出、移动未淹没时间预算、地图未坍缩为单点）。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const AUDIT_SERVICE_SCRIPT := preload("res://src/sim/diagnostics/simulation_health_audit_service.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")

const TEST_SUITES: Array[Script] = [
	preload("res://tests/unit/test_spatial_health_metrics.gd"),
]

const PRIMARY_SEED: int = 271828
const SWEEP_SEEDS: Array[int] = [314159, 161803]
const SWEEP_MONTHS: int = 24
const PHASES_PER_MONTH: int = 6

# 自治运转门槛（零干预长跑必须满足）。
const MIN_ALIVE_CHARACTERS: int = 8
const MIN_JOB_RECORDS_PER_ALIVE: float = 4.0
const MAX_MOVEMENT_TIME_RATIO: float = 0.70
const MIN_OCCUPIED_LOCATIONS: int = 4
const MAX_HOTSPOT_SHARE: float = 0.85


func _init() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	var args: Dictionary = _parse_args()
	var months: int = int(args.get("months", 120))
	var run_sweep: bool = int(args.get("sweep", 1)) != 0
	var failures: Array[String] = []

	print("6B8_RUN months=%d sweep=%s" % [months, str(run_sweep)])
	for suite_script: Script in TEST_SUITES:
		var suite: RefCounted = suite_script.new()
		var suite_failures: Array[String] = suite.run()
		if suite_failures.is_empty():
			print("PASS: %s" % suite_script.resource_path)
		else:
			print("FAIL: %s (%d)" % [suite_script.resource_path, suite_failures.size()])
			failures.append_array(suite_failures)

	var primary: Dictionary = _run_seed(PRIMARY_SEED, months, [24, 60, months] if months > 60 else [months], true)
	if primary.has("fatal"):
		push_error(String(primary["fatal"]))
		quit(2)
		return
	failures.append_array(primary["failures"] as Array[String])

	if run_sweep:
		var sweep_rows: Array[String] = []
		sweep_rows.append(_sweep_row(PRIMARY_SEED, primary["sweep_metrics"]))
		for seed_value: int in SWEEP_SEEDS:
			var side: Dictionary = _run_seed(seed_value, SWEEP_MONTHS, [SWEEP_MONTHS], false)
			if side.has("fatal"):
				push_error(String(side["fatal"]))
				quit(2)
				return
			failures.append_array(side["failures"] as Array[String])
			sweep_rows.append(_sweep_row(seed_value, side["sweep_metrics"]))
		print("6B8_SEED_SWEEP months=%d" % SWEEP_MONTHS)
		for row: String in sweep_rows:
			print("  %s" % row)

	if failures.is_empty():
		print("6B8_OK")
		quit(0)
	else:
		for message: String in failures:
			push_error(message)
		print("6B8_FAIL count=%d" % failures.size())
		quit(1)


func _run_seed(seed_value: int, months: int, checkpoints: Array, verbose: bool) -> Dictionary:
	var failures: Array[String] = []
	SGS.clear_path_cache()
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(seed_value)
	if not errors.is_empty():
		return {"fatal": "种子 %d 初始化失败：%s" % [seed_value, " | ".join(errors)]}
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	controller.set_display_speed(&"instant")
	controller.run_continuously()
	var service: RefCounted = AUDIT_SERVICE_SCRIPT.new()
	var completed_months: int = 0
	var last_metrics: Dictionary = {}
	var run_start_usec: int = Time.get_ticks_usec()
	var checkpoint_marks: Array[String] = []

	for raw_checkpoint: Variant in checkpoints:
		var checkpoint: int = int(raw_checkpoint)
		if checkpoint <= completed_months:
			continue
		for _phase: int in range((checkpoint - completed_months) * PHASES_PER_MONTH):
			if not controller.update(0.0):
				return {"fatal": "种子 %d 运行到 %d 月时阶段推进失败。" % [seed_value, checkpoint]}
		completed_months = checkpoint
		controller.pause()
		var elapsed_ms: int = (Time.get_ticks_usec() - run_start_usec) / 1000
		var report: Dictionary = service.build_report(session, checkpoint)
		last_metrics = report.get("metrics", {})
		checkpoint_marks.append("%d月=%dms" % [checkpoint, elapsed_ms])
		if verbose:
			print("6B8_CHECKPOINT seed=%d months=%d elapsed_ms=%d" % [seed_value, checkpoint, elapsed_ms])
			print(service.format_markdown(report))
		for raw_failure: Variant in report.get("failures", []):
			failures.append("[seed %d / %d月] %s" % [seed_value, checkpoint, String(raw_failure)])
		if verbose:
			for raw_warning: Variant in report.get("warnings", []):
				print("  WARN [seed %d / %d月] %s" % [seed_value, checkpoint, String(raw_warning)])
		if checkpoint != int(checkpoints[-1]):
			controller.run_continuously()

	if verbose:
		print("6B8_TIMING seed=%d %s" % [seed_value, " ".join(checkpoint_marks)])
		_measure_persistence(session, seed_value)
	failures.append_array(_check_autonomy(seed_value, months, last_metrics))
	return {"failures": failures, "sweep_metrics": last_metrics}


## 零干预自治运转判据：世界既没有停摆，也没有被赶路或单点聚集吞掉。
func _check_autonomy(seed_value: int, months: int, metrics: Dictionary) -> Array[String]:
	var failures: Array[String] = []
	var alive: int = int(metrics.get("spatial_alive_character_count", 0))
	if alive < MIN_ALIVE_CHARACTERS:
		failures.append("[seed %d] %d 月后仅剩 %d 名存活人物，世界已停摆。" % [seed_value, months, alive])
	var job_records: int = int(metrics.get("spatial_job_record_count", 0))
	if alive > 0 and float(job_records) / float(alive) < MIN_JOB_RECORDS_PER_ALIVE:
		failures.append("[seed %d] 人均仅 %.1f 条 Job 记录，行为产出不足。" % [seed_value, float(job_records) / float(alive)])
	var movement_ratio: float = float(metrics.get("movement_time_ratio", 0.0))
	if movement_ratio > MAX_MOVEMENT_TIME_RATIO:
		failures.append("[seed %d] 移动时间占比 %.1f%%，超过 %.0f%% 上限。" % [seed_value, 100.0 * movement_ratio, 100.0 * MAX_MOVEMENT_TIME_RATIO])
	var occupied: int = int(metrics.get("occupied_location_count", 0))
	if occupied < MIN_OCCUPIED_LOCATIONS:
		failures.append("[seed %d] 仅 %d 个地点有人驻留，地图已坍缩。" % [seed_value, occupied])
	if alive > 0:
		var hotspot_share: float = float(int(metrics.get("hotspot_character_count", 0))) / float(alive)
		if hotspot_share > MAX_HOTSPOT_SHARE:
			failures.append("[seed %d] %.1f%% 的人物挤在同一地点。" % [seed_value, 100.0 * hotspot_share])
	return failures


func _measure_persistence(session: RefCounted, seed_value: int) -> void:
	var hash_start: int = Time.get_ticks_usec()
	var state_hash: String = session.calculate_state_hash()
	var hash_us: int = Time.get_ticks_usec() - hash_start
	var path: String = "user://6b8_seed_%d.save" % seed_value
	var save_start: int = Time.get_ticks_usec()
	var save_errors: Array[String] = session.save_game(path)
	var save_us: int = Time.get_ticks_usec() - save_start
	if not save_errors.is_empty():
		print("6B8_PERSIST seed=%d save_failed=%s" % [seed_value, " | ".join(save_errors)])
		return
	var size_bytes: int = 0
	var handle: FileAccess = FileAccess.open(path, FileAccess.READ)
	if handle != null:
		size_bytes = handle.get_length()
		handle.close()
	print("6B8_PERSIST seed=%d hash=%s hash_us=%d save_us=%d save_bytes=%d" % [
		seed_value, state_hash, hash_us, save_us, size_bytes,
	])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _sweep_row(seed_value: int, metrics: Dictionary) -> String:
	return "seed=%-6d 存活=%2d 地点利用=%2d/%2d 亚格=%2d 热点地点=%d(%d人) 移动占比=%.1f%% 三大块=%.0f/%.0f/%.0f 缓存命中=%.1f%%(%d次)" % [
		seed_value,
		int(metrics.get("spatial_alive_character_count", 0)),
		int(metrics.get("occupied_location_count", 0)), int(metrics.get("location_count", 0)),
		int(metrics.get("occupied_subgrid_count", 0)),
		int(metrics.get("hotspot_location_runtime_id", 0)), int(metrics.get("hotspot_character_count", 0)),
		100.0 * float(metrics.get("movement_time_ratio", 0.0)),
		100.0 * float(metrics.get("pillar_ratio_cultivation", 0.0)),
		100.0 * float(metrics.get("pillar_ratio_acquisition", 0.0)),
		100.0 * float(metrics.get("pillar_ratio_social", 0.0)),
		100.0 * float(metrics.get("path_cache_hit_ratio", 0.0)), int(metrics.get("path_query_count", 0)),
	]


func _parse_args() -> Dictionary:
	var parsed: Dictionary = {}
	for raw_arg: String in OS.get_cmdline_user_args():
		var parts: PackedStringArray = raw_arg.split("=", true, 1)
		if parts.size() == 2:
			parsed[parts[0].strip_edges()] = parts[1].strip_edges()
	return parsed
