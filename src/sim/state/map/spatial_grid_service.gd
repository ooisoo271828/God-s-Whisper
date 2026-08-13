class_name SpatialGridService
extends RefCounted

## 批次 6 空间权威服务（6B.1）
## 职责（对应方案第 11 节 API 契约）：
##   - 亚格<->宏格换算、边界、邻居、距离、所属宏格、稳定坐标键
##   - 统一同宏格/同亚格/同地点/可交互/可感知谓词
##   - 通用路径与成本估算、正式路径生成（6B.3/6B.4 复用）
## 设计：本服务为"坐标权威 + 距离/路径权威"，不持有 1600 个重型运行时对象；
##       亚格是地址空间，空亚格只作为可寻址坐标存在（方案 5.2）。
##       宏格由亚格坐标整除派生，仅用于领土/经济聚合（6A 决策：宏格=派生层，非双权威）。

const SUBGRID_PER_MACRO: int = 5          # 1 宏格 = 5×5 亚格
const MACRO_GRID: int = 8                 # 8×8 宏格
const SUBGRID_GRID: int = MACRO_GRID * SUBGRID_PER_MACRO  # 40×40 = 1600 亚格
const DAYS_PER_SUBGRID_BASE: float = 6.0  # 方案已确认：30 日 = 1 仙尺 = 5 亚格 → 6 日/亚格
const SQRT2: float = 1.4142135623730951

# ----------------------------------------------------------------------------
# 坐标换算
# ----------------------------------------------------------------------------
static func subgrid_to_macro(ax: int, ay: int) -> Vector2i:
	return Vector2i(ax / SUBGRID_PER_MACRO, ay / SUBGRID_PER_MACRO)


static func macro_to_subgrid_origin(mx: int, my: int) -> Vector2i:
	return Vector2i(mx * SUBGRID_PER_MACRO, my * SUBGRID_PER_MACRO)


static func is_valid_subgrid(ax: int, ay: int) -> bool:
	return ax >= 0 and ay >= 0 and ax < SUBGRID_GRID and ay < SUBGRID_GRID


static func is_valid_macro(mx: int, my: int) -> bool:
	return mx >= 0 and my >= 0 and mx < MACRO_GRID and my < MACRO_GRID


static func subgrid_key(ax: int, ay: int) -> String:
	return "%d,%d" % [ax, ay]


static func macro_key(mx: int, my: int) -> String:
	return "%d,%d" % [mx, my]


# ----------------------------------------------------------------------------
# 距离（守"距离=时间"不变量：对角走 √2 距离，花 √2 时间）
# ----------------------------------------------------------------------------
static func manhattan_subgrid(ax: int, ay: int, bx: int, by: int) -> int:
	return absi(ax - bx) + absi(ay - by)


static func manhattan_macro(mx: int, my: int, nx: int, ny: int) -> int:
	return absi(mx - nx) + absi(my - ny)


## 两点间 8 向最短路径的"亚格距离当量"（正交 1，对角 √2）。
static func path_distance_subgrid(ax: int, ay: int, bx: int, by: int) -> float:
	var dx: int = absi(ax - bx)
	var dy: int = absi(ay - by)
	var mnx: int = mini(dx, dy)
	var mny: int = maxi(dx, dy)
	return float(mny - mnx) + SQRT2 * float(mnx)


## 两点间移动耗时（天）。diag="euclid" 用 √2 加权；"cheby" 对角同价。
static func path_days_subgrid(ax: int, ay: int, bx: int, by: int, days_per_sub: float = DAYS_PER_SUBGRID_BASE, diag: String = "euclid") -> float:
	var dx: int = absi(ax - bx)
	var dy: int = absi(ay - by)
	if diag == "cheby":
		return days_per_sub * float(maxi(dx, dy))
	var mnx: int = mini(dx, dy)
	var mny: int = maxi(dx, dy)
	return days_per_sub * float(mny - mnx) + days_per_sub * SQRT2 * float(mnx)


# ----------------------------------------------------------------------------
# 邻居（八向，确定顺序：顺时针自正东 E 起，符合直觉且稳定）
# 顺序：E(1,0) NE(1,1) N(0,1) NW(-1,1) W(-1,0) SW(-1,-1) S(0,-1) SE(1,-1)
# ----------------------------------------------------------------------------
static func neighbors_8(ax: int, ay: int) -> Array[Vector2i]:
	var order: Array[Vector2i] = [
		Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1),
		Vector2i(-1, 0), Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1)
	]
	var out: Array[Vector2i] = []
	for d: Vector2i in order:
		var nx: int = ax + d.x
		var ny: int = ay + d.y
		if is_valid_subgrid(nx, ny):
			out.append(Vector2i(nx, ny))
	return out


# ----------------------------------------------------------------------------
# 空间谓词（业务统一调用，禁止散落比较 cell/location runtime_id）
# ----------------------------------------------------------------------------
## 同宏格：仅坐标派生的宏观同区判断（不保证同地/会面/接敌）。
static func same_macro(ax: int, ay: int, bx: int, by: int) -> bool:
	return subgrid_to_macro(ax, ay) == subgrid_to_macro(bx, by)


## 同亚格：精确同坐标。
static func same_subgrid(ax: int, ay: int, bx: int, by: int) -> bool:
	return ax == bx and ay == by


## 可交互：同亚格或曼哈顿距离 <= radius（默认相邻 1 亚格）。
static func can_interact(ax: int, ay: int, bx: int, by: int, radius: int = 1) -> bool:
	return manhattan_subgrid(ax, ay, bx, by) <= radius


## 可感知：半径内（后续批次 5 痕迹/异象/气息复用；首版仅距离判断）。
static func can_perceive(ax: int, ay: int, bx: int, by: int, radius: int) -> bool:
	return manhattan_subgrid(ax, ay, bx, by) <= radius


# ----------------------------------------------------------------------------
# 路径生成（6B.3/6B.4 复用）
# Dijkstra，成本 = 亚格距离当量（正交 1，对角 √2）。
# 确定性：代价相等时按 subgrid_key 字典序打破并列。
# is_blocked(ax,ay)->bool 可选；缺省全部可通行（首版无地形/阻挡）。
# ----------------------------------------------------------------------------
static func find_path(start: Vector2i, goal: Vector2i, is_blocked: Callable = Callable()) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if not is_valid_subgrid(start.x, start.y) or not is_valid_subgrid(goal.x, goal.y):
		return result
	if is_blocked.is_valid() and is_blocked.call(goal.x, goal.y):
		return result  # 目标不可达
	if start == goal:
		result.append(start)
		return result

	var cost: Dictionary = {}        # key -> float
	var prev: Dictionary = {}         # key -> Vector2i
	var visited: Dictionary = {}      # key -> true
	cost[subgrid_key(start.x, start.y)] = 0.0
	var open: Array = [[0.0, subgrid_key(start.x, start.y), start]]

	while not open.is_empty():
		# open 已保持按 (cost, key) 升序，pop_front 即代价最小（PERF-001 修复：移除每轮全量 sort_custom）
		var cur: Array = open.pop_front()
		var cur_key: String = cur[1]
		var cur_coord: Vector2i = cur[2]
		if visited.has(cur_key):
			continue
		visited[cur_key] = true
		if cur_coord == goal:
			# 回溯
			var node: Vector2i = goal
			while true:
				result.push_front(node)
				if node == start:
					break
				node = prev[subgrid_key(node.x, node.y)]
			return result
		for nxt: Vector2i in neighbors_8(cur_coord.x, cur_coord.y):
			if is_blocked.is_valid() and is_blocked.call(nxt.x, nxt.y):
				continue
			var nkey: String = subgrid_key(nxt.x, nxt.y)
			if visited.has(nkey):
				continue
			var step: float = 1.0 if (nxt.x == cur_coord.x or nxt.y == cur_coord.y) else SQRT2
			var nc: float = cost[cur_key] + step
			if not cost.has(nkey) or nc < float(cost[nkey]):
				cost[nkey] = nc
				prev[nkey] = cur_coord
				_insert_open_sorted(open, [nc, nkey, nxt])
	return result  # 空 = 不可达


## 开集二分插入：维护 open 始终按 (cost, key) 升序，pop_front 即最小。
## 取代每轮全量 sort_custom 重排（PERF-001 冷路径尖峰，V²logV -> V² 常数优化）。
static func _insert_open_sorted(open: Array, item: Array) -> void:
	var lo: int = 0
	var hi: int = open.size()
	while lo < hi:
		var mid: int = int((lo + hi) / 2)
		var m: Array = open[mid]
		if m[0] < item[0] or (m[0] == item[0] and m[1] < item[1]):
			lo = mid + 1
		else:
			hi = mid
	open.insert(lo, item)


## 路径耗时（天）：沿路径逐段按 √2 规则累加。
static func path_days(route: Array[Vector2i], days_per_sub: float = DAYS_PER_SUBGRID_BASE) -> float:
	var total: float = 0.0
	for i in range(1, route.size()):
		total += path_days_subgrid(route[i - 1].x, route[i - 1].y, route[i].x, route[i].y, days_per_sub)
	return total


# ----------------------------------------------------------------------------
# 6B.3 路径缓存（纯派生数据，不进存档、不进状态哈希）
# 仅缓存"无阻挡"的默认地形路径；带 is_blocked 的调用一律绕过缓存。
# 有界：超过 CACHE_CAPACITY 时按插入顺序淘汰最早的一半，避免 1600×1600 无界膨胀。
# 确定性保证：缓存命中返回的是 find_path 的等值副本，调用方拿到的永远是独立数组。
# ----------------------------------------------------------------------------
const PATH_CACHE_CAPACITY: int = 4096

static var _path_cache: Dictionary = {}
static var _path_cache_order: Array[String] = []
static var _path_cache_hits: int = 0
static var _path_cache_misses: int = 0


static func _path_cache_key(start: Vector2i, goal: Vector2i) -> String:
	return "%d,%d|%d,%d" % [start.x, start.y, goal.x, goal.y]


## 带缓存的路径查询。语义与 find_path 完全一致，只是复用已算结果。
static func find_path_cached(start: Vector2i, goal: Vector2i, is_blocked: Callable = Callable()) -> Array[Vector2i]:
	if is_blocked.is_valid():
		# 阻挡集合是外部可变输入，缓存会失真：直接透传。
		return find_path(start, goal, is_blocked)
	var key: String = _path_cache_key(start, goal)
	if _path_cache.has(key):
		_path_cache_hits += 1
		return _copy_path(_path_cache[key])
	_path_cache_misses += 1
	var path: Array[Vector2i] = find_path(start, goal)
	_path_cache[key] = _copy_path(path)
	_path_cache_order.append(key)
	if _path_cache_order.size() > PATH_CACHE_CAPACITY:
		_evict_path_cache_half()
	return _copy_path(path)


static func _copy_path(src: Array[Vector2i]) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for p: Vector2i in src:
		out.append(p)
	return out


static func _evict_path_cache_half() -> void:
	var drop: int = _path_cache_order.size() / 2
	for i in range(drop):
		_path_cache.erase(_path_cache_order[i])
	_path_cache_order = _path_cache_order.slice(drop)


## 地图/阻挡/存档读入等任何可能改变可通行性的时机必须调用。
static func clear_path_cache() -> void:
	_path_cache.clear()
	_path_cache_order.clear()
	_path_cache_hits = 0
	_path_cache_misses = 0


## 观测用（健康度量 6B.8 采集），不参与任何权威判定。
static func path_cache_stats() -> Dictionary:
	return {
		"size": _path_cache.size(),
		"capacity": PATH_CACHE_CAPACITY,
		"hits": _path_cache_hits,
		"misses": _path_cache_misses,
	}


## 诊断用：当前缓存 key 列表（测试/审计定位用，非权威）。
static func path_cache_keys() -> Array:
	return _path_cache.keys()


# ----------------------------------------------------------------------------
# 6B.3 有界候选查询：禁止"全图 1600 亚格线性扫描"式的候选枚举。
# ----------------------------------------------------------------------------
## 以 center 为心、radius 为半径的亚格包围盒（已按 40×40 边界夹紧）。
static func bounded_subgrid_range(cx: int, cy: int, radius: int) -> Rect2i:
	var r: int = maxi(radius, 0)
	var x0: int = maxi(cx - r, 0)
	var y0: int = maxi(cy - r, 0)
	var x1: int = mini(cx + r, SUBGRID_GRID - 1)
	var y1: int = mini(cy + r, SUBGRID_GRID - 1)
	if x1 < x0 or y1 < y0:
		return Rect2i(0, 0, 0, 0)
	return Rect2i(x0, y0, x1 - x0 + 1, y1 - y0 + 1)


## 半径内所有合法亚格，行序（y 升序、同 y 内 x 升序）确定枚举。
## metric="manhattan"（默认，与 can_interact/can_perceive 同度量）或 "chebyshev"（整块包围盒）。
static func subgrids_within_radius(cx: int, cy: int, radius: int, metric: String = "manhattan") -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var box: Rect2i = bounded_subgrid_range(cx, cy, radius)
	if box.size.x <= 0 or box.size.y <= 0:
		return out
	for y in range(box.position.y, box.position.y + box.size.y):
		for x in range(box.position.x, box.position.x + box.size.x):
			if metric == "manhattan" and manhattan_subgrid(cx, cy, x, y) > radius:
				continue
			out.append(Vector2i(x, y))
	return out


## 半径内覆盖到的宏格集合（领土/经济聚合查询用），按 (my, mx) 行序去重。
static func macros_within_subgrid_radius(cx: int, cy: int, radius: int) -> Array[Vector2i]:
	var box: Rect2i = bounded_subgrid_range(cx, cy, radius)
	var out: Array[Vector2i] = []
	if box.size.x <= 0 or box.size.y <= 0:
		return out
	var m0: Vector2i = subgrid_to_macro(box.position.x, box.position.y)
	var m1: Vector2i = subgrid_to_macro(box.position.x + box.size.x - 1, box.position.y + box.size.y - 1)
	for my in range(m0.y, m1.y + 1):
		for mx in range(m0.x, m1.x + 1):
			out.append(Vector2i(mx, my))
	return out


# ----------------------------------------------------------------------------
# 6B.4 移动工作量换算（唯一权威）
# 所有移动 Job（计划驱动 / 组织任务驱动）都必须经此换算，禁止各自用 route.distance。
# 口径：亚格路径耗时（6 日/亚格基准，对角 √2）× 1440 分钟/日。
# ----------------------------------------------------------------------------
const MINUTES_PER_STANDARD_DAY: int = 1440


## 起止亚格 -> 移动 Job 工作量（分钟）。
## 有路径：逐段 √2 累加；无路径（理论上仅越界/全阻挡）：退化为曼哈顿直线估算，
## 保证永不返回 0，避免出现零工作量 Job 造成的调度死循环。
static func travel_workload_minutes(start: Vector2i, goal: Vector2i, days_per_sub: float = DAYS_PER_SUBGRID_BASE) -> int:
	var path: Array[Vector2i] = find_path_cached(start, goal)
	var days: float = 0.0
	if path.is_empty():
		days = float(manhattan_subgrid(start.x, start.y, goal.x, goal.y)) * days_per_sub
	else:
		days = path_days(path, days_per_sub)
	return maxi(1, ceili(days * float(MINUTES_PER_STANDARD_DAY)))


## 沿已规划路径，按已行进天数返回当前所在亚格（用于移动途中的权威位置表达）。
## traveled_days <= 0 返回起点；超过路径总长返回终点。无路径返回 (-1,-1)。
static func path_position_at_days(path: Array[Vector2i], traveled_days: float, days_per_sub: float = DAYS_PER_SUBGRID_BASE) -> Vector2i:
	if path.is_empty():
		return Vector2i(-1, -1)
	if traveled_days <= 0.0:
		return path[0]
	var acc: float = 0.0
	for i in range(1, path.size()):
		var seg: float = path_days_subgrid(path[i - 1].x, path[i - 1].y, path[i].x, path[i].y, days_per_sub)
		if acc + seg >= traveled_days:
			return path[i]
		acc += seg
	return path[-1]
