extends RefCounted

## 6B.3 T1：路径缓存与有界候选查询。
## 关注三条不变量：
##   1. 缓存命中结果与无缓存计算完全一致，且返回独立副本（外部改不脏缓存）；
##   2. 有界候选查询的边界夹紧、度量口径、枚举顺序确定；
##   3. 缓存/派生索引不入档：读档后重建仍与建局时一致。
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")
const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_cache_consistency(failures)
	_test_cache_copy_isolation(failures)
	_test_cache_eviction_bounded(failures)
	_test_bounded_range(failures)
	_test_radius_enumeration(failures)
	_test_map_candidate_query(failures)
	return failures


func _test_cache_consistency(failures: Array[String]) -> void:
	SGS.clear_path_cache()
	var pairs: Array[Array] = [
		[Vector2i(0, 0), Vector2i(7, 3)],
		[Vector2i(39, 39), Vector2i(0, 0)],
		[Vector2i(12, 5), Vector2i(12, 5)],
		[Vector2i(3, 30), Vector2i(30, 3)],
	]
	for pair: Array in pairs:
		var raw: Array[Vector2i] = SGS.find_path(pair[0], pair[1])
		var first: Array[Vector2i] = SGS.find_path_cached(pair[0], pair[1])
		var second: Array[Vector2i] = SGS.find_path_cached(pair[0], pair[1])
		_check(failures, raw == first, "缓存首次结果应与直算一致：%s->%s。" % [pair[0], pair[1]])
		_check(failures, first == second, "缓存命中结果应与首次一致：%s->%s。" % [pair[0], pair[1]])
	var stats: Dictionary = SGS.path_cache_stats()
	_check(failures, int(stats["hits"]) == pairs.size(), "命中次数应等于重复查询次数（实际=%d）。" % int(stats["hits"]))
	_check(failures, int(stats["misses"]) == pairs.size(), "未命中次数应等于唯一查询数（实际=%d）。" % int(stats["misses"]))
	# 带阻挡的调用必须绕过缓存，且结果正确（此处阻挡整列 x=5，起终点分列两侧仍应绕行可达）
	var blocked := func(ax: int, _ay: int) -> bool: return ax == 5
	var blocked_path: Array[Vector2i] = SGS.find_path_cached(Vector2i(4, 0), Vector2i(6, 0), blocked)
	_check(failures, blocked_path.is_empty() or not _path_touches_column(blocked_path, 5), "带阻挡调用不应返回缓存中的穿墙路径。")
	_check(failures, int(SGS.path_cache_stats()["size"]) == pairs.size(), "带阻挡调用不应写入缓存。")


func _path_touches_column(path: Array[Vector2i], column: int) -> bool:
	for p: Vector2i in path:
		if p.x == column:
			return true
	return false


func _test_cache_copy_isolation(failures: Array[String]) -> void:
	SGS.clear_path_cache()
	var a: Array[Vector2i] = SGS.find_path_cached(Vector2i(1, 1), Vector2i(6, 6))
	var original_size: int = a.size()
	a.clear()
	var b: Array[Vector2i] = SGS.find_path_cached(Vector2i(1, 1), Vector2i(6, 6))
	_check(failures, b.size() == original_size, "调用方清空返回值不应污染缓存（期望=%d 实际=%d）。" % [original_size, b.size()])


func _test_cache_eviction_bounded(failures: Array[String]) -> void:
	SGS.clear_path_cache()
	# 灌入超过容量的短路径，验证缓存有界且淘汰后仍能正确重算。
	var count: int = SGS.PATH_CACHE_CAPACITY + 64
	for i in range(count):
		var sx: int = i % 40
		var sy: int = (i / 40) % 40
		SGS.find_path_cached(Vector2i(sx, sy), Vector2i(mini(sx + 1, 39), sy))
	var size: int = int(SGS.path_cache_stats()["size"])
	_check(failures, size <= SGS.PATH_CACHE_CAPACITY, "缓存必须有界（容量=%d 实际=%d）。" % [SGS.PATH_CACHE_CAPACITY, size])
	var recomputed: Array[Vector2i] = SGS.find_path_cached(Vector2i(0, 0), Vector2i(1, 0))
	_check(failures, recomputed == SGS.find_path(Vector2i(0, 0), Vector2i(1, 0)), "淘汰后重算结果仍应与直算一致。")
	SGS.clear_path_cache()
	_check(failures, int(SGS.path_cache_stats()["size"]) == 0, "clear_path_cache 后缓存应为空。")


func _test_bounded_range(failures: Array[String]) -> void:
	var center: Rect2i = SGS.bounded_subgrid_range(20, 20, 3)
	_check(failures, center == Rect2i(17, 17, 7, 7), "内部包围盒应为 7×7（实际=%s）。" % str(center))
	var corner: Rect2i = SGS.bounded_subgrid_range(0, 0, 3)
	_check(failures, corner == Rect2i(0, 0, 4, 4), "左下角包围盒应被夹紧为 4×4（实际=%s）。" % str(corner))
	var far: Rect2i = SGS.bounded_subgrid_range(39, 39, 5)
	_check(failures, far == Rect2i(34, 34, 6, 6), "右上角包围盒应被夹紧为 6×6（实际=%s）。" % str(far))
	var zero: Rect2i = SGS.bounded_subgrid_range(10, 10, 0)
	_check(failures, zero == Rect2i(10, 10, 1, 1), "半径 0 应只含自身（实际=%s）。" % str(zero))


func _test_radius_enumeration(failures: Array[String]) -> void:
	var manhattan: Array[Vector2i] = SGS.subgrids_within_radius(20, 20, 2, "manhattan")
	_check(failures, manhattan.size() == 13, "半径 2 曼哈顿邻域应为 13 格（实际=%d）。" % manhattan.size())
	var cheby: Array[Vector2i] = SGS.subgrids_within_radius(20, 20, 2, "chebyshev")
	_check(failures, cheby.size() == 25, "半径 2 切比雪夫邻域应为 25 格（实际=%d）。" % cheby.size())
	for coord: Vector2i in manhattan:
		_check(failures, SGS.can_perceive(20, 20, coord.x, coord.y, 2), "曼哈顿邻域应与 can_perceive 同口径：%s。" % str(coord))
	# 枚举顺序确定：行序（y 升序、同 y 内 x 升序）
	var ordered: bool = true
	for i in range(1, manhattan.size()):
		var prev: Vector2i = manhattan[i - 1]
		var cur: Vector2i = manhattan[i]
		if cur.y < prev.y or (cur.y == prev.y and cur.x <= prev.x):
			ordered = false
			break
	_check(failures, ordered, "邻域枚举必须是确定的行序。")
	# 边界不越界
	for coord: Vector2i in SGS.subgrids_within_radius(1, 1, 5, "chebyshev"):
		_check(failures, SGS.is_valid_subgrid(coord.x, coord.y), "邻域枚举不得越界：%s。" % str(coord))
	var macros: Array[Vector2i] = SGS.macros_within_subgrid_radius(20, 20, 2)
	_check(failures, macros.size() == 4, "跨宏格边界半径 2 应覆盖 4 个宏格（实际=%d）。" % macros.size())


func _test_map_candidate_query(failures: Array[String]) -> void:
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		failures.append("6B.3 配置加载失败：%s" % " | ".join(config_result.errors))
		return
	var catalog: ConfigCatalog = config_result.catalog
	var world := WorldState.new()
	world.initialize(271828, catalog.data_version, catalog.manifest_hash)
	var berr: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not berr.is_empty():
		failures.append("6B.3 建局失败：%s" % " | ".join(berr))
		return

	# 全图半径应能覆盖到全部地点，且不重不漏。
	var all_ids: Array[int] = world.map_state.find_location_ids_within_radius(20, 20, 200, [] as Array[StringName], "chebyshev")
	_check(failures, all_ids.size() == world.map_state.get_location_count(),
		"超大半径应覆盖全部地点（期望=%d 实际=%d）。" % [world.map_state.get_location_count(), all_ids.size()])
	var seen: Dictionary = {}
	var sorted_ok: bool = true
	for i in range(all_ids.size()):
		if seen.has(all_ids[i]):
			failures.append("6B.3 候选查询: 候选不得重复：%d。" % all_ids[i])
		seen[all_ids[i]] = true
		if i > 0 and all_ids[i] <= all_ids[i - 1]:
			sorted_ok = false
	_check(failures, sorted_ok, "候选返回必须按 runtime_id 升序。")

	# 有界性：小半径必须显著少于全量。
	var near: Array[int] = world.map_state.find_location_ids_within_radius(20, 20, 3)
	_check(failures, near.size() < all_ids.size(), "小半径候选应远少于全量（实际=%d/%d）。" % [near.size(), all_ids.size()])
	for runtime_id: int in near:
		var location: Variant = world.map_state.get_location(runtime_id)
		_check(failures, SGS.manhattan_subgrid(20, 20, int(location.subgrid_x), int(location.subgrid_y)) <= 3,
			"半径内候选必须真的在半径内：%d。" % runtime_id)

	# 类型过滤只保留匹配项。
	var anchors: Array[int] = world.map_state.find_location_ids_within_radius(20, 20, 200, [&"travel_anchor"] as Array[StringName], "chebyshev")
	# 2026-08-09：neutral_hub 概念废除后，原 4 个 hub 点已改为 travel_anchor，总数 64 → 68。
	_check(failures, anchors.size() == 68, "旅行锚点应恰有 68 个（实际=%d）。" % anchors.size())

	# 就近查询：结果按亚格距离当量升序。
	var nearest: Array[int] = world.map_state.find_nearest_location_ids(20, 20, 5, [&"travel_anchor"] as Array[StringName])
	_check(failures, nearest.size() == 5, "就近查询应返回 5 个候选（实际=%d）。" % nearest.size())
	var prev_distance: float = -1.0
	for runtime_id: int in nearest:
		var location: Variant = world.map_state.get_location(runtime_id)
		var d: float = SGS.path_distance_subgrid(20, 20, int(location.subgrid_x), int(location.subgrid_y))
		_check(failures, d >= prev_distance - 0.000001, "就近查询必须按距离升序（%f < %f）。" % [d, prev_distance])
		prev_distance = d

	# 派生索引可幂等重建，结果一致。
	var before: Array[int] = world.map_state.find_location_ids_within_radius(10, 10, 6)
	world.map_state.rebuild_spatial_index()
	world.map_state.rebuild_spatial_index()
	var after: Array[int] = world.map_state.find_location_ids_within_radius(10, 10, 6)
	_check(failures, before == after, "重建派生索引必须幂等且结果一致。")

	# 索引不进规范字典（不入哈希、不入档）。
	var canonical: Dictionary = world.map_state.to_canonical_dict()
	_check(failures, canonical.keys() == ["cells", "height", "locations", "routes", "width"],
		"派生索引不得出现在规范字典中（实际键=%s）。" % str(canonical.keys()))


func _check(failures: Array[String], condition: bool, message: String) -> void:
	if not condition:
		failures.append("6B.3 缓存/候选: " + message)
