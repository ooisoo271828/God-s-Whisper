extends SceneTree

## 6A.4 性能预算实测基准。
##
## 方案 7.5 要求"不得凭空先写一个绝对毫秒数字"，本基准提供真实来源：
##   - 单次路径查询：中位 / P95 / 最大 / 路径长度分布
##   - 缓存命中路径查询：中位 / P95
##   - 范围查询：不同半径下的耗时
##   - 最近地点查询：不同 limit 下的耗时
##
## 采样确定性：固定种子 RandomNumberGenerator，重复运行结果稳定可比。
## 用法：--script res://tests/bench_6a4_spatial.gd

const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")
const WORLD_BOOTSTRAP_SERVICE_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")

const BENCH_SEED: int = 20260806
const PATH_SAMPLES: int = 2000
const RANGE_SAMPLES: int = 400
const RADII: Array[int] = [2, 5, 10, 20, 40]
const NEAREST_LIMITS: Array[int] = [1, 5, 20]


func _init() -> void:
	call_deferred("_run_bench")


func _run_bench() -> void:
	print("6A4_BENCH_BEGIN grid=%dx%d samples=%d" % [SGS.SUBGRID_GRID, SGS.SUBGRID_GRID, PATH_SAMPLES])
	_bench_pathfinding()
	_bench_range_queries()
	print("6A4_BENCH_END")
	quit(0)


func _bench_pathfinding() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = BENCH_SEED
	var pairs: Array[Vector2i] = []
	var goals: Array[Vector2i] = []
	for _i: int in range(PATH_SAMPLES):
		pairs.append(Vector2i(rng.randi_range(0, SGS.SUBGRID_GRID - 1), rng.randi_range(0, SGS.SUBGRID_GRID - 1)))
		goals.append(Vector2i(rng.randi_range(0, SGS.SUBGRID_GRID - 1), rng.randi_range(0, SGS.SUBGRID_GRID - 1)))

	# 冷查询：直接走 Dijkstra，不经缓存。
	SGS.clear_path_cache()
	var cold_us: Array[int] = []
	var lengths: Array[int] = []
	var total_start: int = Time.get_ticks_usec()
	for i: int in range(PATH_SAMPLES):
		var t0: int = Time.get_ticks_usec()
		var path: Array[Vector2i] = SGS.find_path(pairs[i], goals[i])
		cold_us.append(Time.get_ticks_usec() - t0)
		lengths.append(path.size())
	var cold_total_ms: float = float(Time.get_ticks_usec() - total_start) / 1000.0
	_print_stats("6A4_PATH_COLD", cold_us, "us")
	_print_stats("6A4_PATH_LENGTH", lengths, "格")
	print("6A4_PATH_COLD_TOTAL samples=%d total_ms=%.1f avg_us=%.1f" % [PATH_SAMPLES, cold_total_ms, cold_total_ms * 1000.0 / float(PATH_SAMPLES)])

	# 热查询：先灌满缓存，再重复同一批查询测命中开销。
	SGS.clear_path_cache()
	for i: int in range(PATH_SAMPLES):
		SGS.find_path_cached(pairs[i], goals[i])
	var warm_us: Array[int] = []
	var warm_start: int = Time.get_ticks_usec()
	for i: int in range(PATH_SAMPLES):
		var t0: int = Time.get_ticks_usec()
		SGS.find_path_cached(pairs[i], goals[i])
		warm_us.append(Time.get_ticks_usec() - t0)
	var warm_total_ms: float = float(Time.get_ticks_usec() - warm_start) / 1000.0
	_print_stats("6A4_PATH_WARM", warm_us, "us")
	var stats: Dictionary = SGS.path_cache_stats()
	print("6A4_PATH_WARM_TOTAL samples=%d total_ms=%.1f cache_size=%d hits=%d misses=%d" % [
		PATH_SAMPLES, warm_total_ms, int(stats["size"]), int(stats["hits"]), int(stats["misses"]),
	])
	SGS.clear_path_cache()


func _bench_range_queries() -> void:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(271828)
	if not errors.is_empty():
		push_error("6A.4 范围查询基准初始化失败：%s" % " | ".join(errors))
		return
	var world: Variant = session.get_world_state_reference()
	var map_state: Variant = world.map_state
	print("6A4_RANGE_CONTEXT locations=%d routes=%d" % [map_state.get_location_count(), map_state.get_route_count()])

	var rng := RandomNumberGenerator.new()
	rng.seed = BENCH_SEED
	var centers: Array[Vector2i] = []
	for _i: int in range(RANGE_SAMPLES):
		centers.append(Vector2i(rng.randi_range(0, SGS.SUBGRID_GRID - 1), rng.randi_range(0, SGS.SUBGRID_GRID - 1)))

	for radius: int in RADII:
		var samples_us: Array[int] = []
		var hit_counts: Array[int] = []
		for center: Vector2i in centers:
			var t0: int = Time.get_ticks_usec()
			var ids: Array[int] = map_state.find_location_ids_within_radius(center.x, center.y, radius)
			samples_us.append(Time.get_ticks_usec() - t0)
			hit_counts.append(ids.size())
		_print_stats("6A4_RANGE_r%d" % radius, samples_us, "us")
		_print_stats("6A4_RANGE_r%d_HITS" % radius, hit_counts, "个")

	for limit: int in NEAREST_LIMITS:
		var samples_us: Array[int] = []
		for center: Vector2i in centers:
			var t0: int = Time.get_ticks_usec()
			map_state.find_nearest_location_ids(center.x, center.y, limit)
			samples_us.append(Time.get_ticks_usec() - t0)
		_print_stats("6A4_NEAREST_limit%d" % limit, samples_us, "us")


func _print_stats(label: String, raw_samples: Array[int], unit: String) -> void:
	if raw_samples.is_empty():
		print("%s (无样本)" % label)
		return
	var samples: Array[int] = raw_samples.duplicate()
	samples.sort()
	var count: int = samples.size()
	var total: int = 0
	for value: int in samples:
		total += value
	var median: int = samples[count / 2]
	var p95: int = samples[mini(count - 1, int(floor(float(count) * 0.95)))]
	print("%s n=%d 中位=%d%s P95=%d%s 最大=%d%s 均值=%.1f%s 最小=%d%s" % [
		label, count, median, unit, p95, unit, samples[count - 1], unit,
		float(total) / float(count), unit, samples[0], unit,
	])
