extends RefCounted

const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")

## 6B.1 T1 单测：空间权威服务（坐标/距离/邻居/谓词/路径）
## 不依赖 WorldState，纯坐标层验证；6B.3/6B.4 路径行为在集成测试中再覆盖。

func run() -> Array[String]:
	var failures: Array[String] = []
	var s := SGS.new()

	# --- 换算 ---
	var m := SGS.subgrid_to_macro(0, 0)
	_check(failures, m == Vector2i(0, 0), "subgrid(0,0)->macro(0,0)")
	m = SGS.subgrid_to_macro(24, 24)   # 4*5+4, 4*5+4
	_check(failures, m == Vector2i(4, 4), "subgrid(24,24)->macro(4,4)")
	m = SGS.subgrid_to_macro(39, 39)   # 7*5+4
	_check(failures, m == Vector2i(7, 7), "subgrid(39,39)->macro(7,7)")
	var o := SGS.macro_to_subgrid_origin(3, 2)
	_check(failures, o == Vector2i(15, 10), "macro(3,2)->origin(15,10)")
	_check(failures, SGS.is_valid_subgrid(0, 0), "valid (0,0)")
	_check(failures, SGS.is_valid_subgrid(39, 39), "valid (39,39)")
	_check(failures, not SGS.is_valid_subgrid(40, 0), "invalid (40,0)")
	_check(failures, not SGS.is_valid_subgrid(-1, 0), "invalid (-1,0)")
	_check(failures, not SGS.is_valid_macro(8, 0), "invalid macro (8,0)")

	# --- 距离 ---
	_check(failures, SGS.manhattan_subgrid(0, 0, 3, 4) == 7, "manhattan 3+4=7")
	_check(failures, SGS.manhattan_macro(0, 0, 2, 3) == 5, "macro manhattan 2+3=5")
	# 对角 (0,0)->(3,3): 3 步对角 = 3*√2
	var pd := SGS.path_distance_subgrid(0, 0, 3, 3)
	_check(failures, absf(pd - 3.0 * SGS.SQRT2) < 1e-6, "diag dist 3√2")
	# 正交 (0,0)->(5,0): 5 步正交 = 5
	_check(failures, absf(SGS.path_distance_subgrid(0, 0, 5, 0) - 5.0) < 1e-6, "ortho dist 5")
	# path_days: 6 日/亚格，对角 3√2 步 -> 18√2 天
	var d6 := SGS.path_days_subgrid(0, 0, 3, 3, 6.0, "euclid")
	_check(failures, absf(d6 - 18.0 * SGS.SQRT2) < 1e-6, "diag days 18√2")
	# cheby 对角同价：3 步 * 6 = 18 天（短于 euclid）
	var d6c := SGS.path_days_subgrid(0, 0, 3, 3, 6.0, "cheby")
	_check(failures, absf(d6c - 18.0) < 1e-6, "cheby diag days 18")
	_check(failures, d6c < d6, "cheby 对角比 euclid 快（免费加速）")

	# --- 邻居（八向，确定性顺序）---
	var nb := SGS.neighbors_8(5, 5)
	_check(failures, nb.size() == 8, "内部点 8 邻居")
	var nb_corner := SGS.neighbors_8(0, 0)
	_check(failures, nb_corner.size() == 3, "角点 3 邻居")
	# 顺序确定：dy 外、dx 内 -> (1,0),(1,1),(0,1),(-1,1),(-1,0),(-1,-1),(0,-1),(1,-1)
	_check(failures, nb_corner[0] == Vector2i(1, 0), "角点邻居[0]=(1,0)")
	_check(failures, nb_corner[1] == Vector2i(1, 1), "角点邻居[1]=(1,1)")

	# --- 谓词 ---
	_check(failures, SGS.same_macro(2, 2, 4, 4), "同宏格 (2,2),(4,4)")
	_check(failures, not SGS.same_macro(2, 2, 6, 6), "异宏格 (2,2),(6,6)")
	_check(failures, SGS.same_subgrid(2, 2, 2, 2), "同亚格")
	_check(failures, not SGS.same_subgrid(2, 2, 2, 3), "异亚格")
	_check(failures, SGS.can_interact(2, 2, 3, 2, 1), "可交互 邻接")
	_check(failures, not SGS.can_interact(2, 2, 4, 2, 1), "不可交互 距2")
	_check(failures, SGS.can_interact(2, 2, 4, 2, 2), "可交互 半径2")

	# --- 路径（全可通行）---
	var p1 := s.find_path(Vector2i(0, 0), Vector2i(5, 0))
	_check(failures, p1.size() == 6, "直线路径长度 6")
	_check(failures, p1[0] == Vector2i(0, 0) and p1[-1] == Vector2i(5, 0), "直线端点正确")
	var p2 := s.find_path(Vector2i(0, 0), Vector2i(3, 3))
	_check(failures, p2.size() == 4, "对角路径 4 节点 (3 步)")
	_check(failures, p2[-1] == Vector2i(3, 3), "对角终点正确")
	# 确定性：同起终点两次结果一致
	var p2b := s.find_path(Vector2i(0, 0), Vector2i(3, 3))
	_check(failures, p2 == p2b, "路径确定性可复现")
	# 绕障：堵住直线中段，路径应绕行且仍到达
	var blocker := func(ax: int, ay: int) -> bool:
		return ax == 2 and ay == 0
	var p3 := s.find_path(Vector2i(0, 0), Vector2i(5, 0), blocker)
	_check(failures, not p3.is_empty(), "绕障路径存在")
	_check(failures, p3[-1] == Vector2i(5, 0), "绕障终点正确")
	_check(failures, not p3.has(Vector2i(2, 0)), "绕障不含阻挡点")
	# 不可达：目标本身被堵
	var block_goal := func(ax: int, ay: int) -> bool:
		return ax == 5 and ay == 0
	var p4 := s.find_path(Vector2i(0, 0), Vector2i(5, 0), block_goal)
	_check(failures, p4.is_empty(), "目标被堵则不可达")
	# 起点==终点
	var p5 := s.find_path(Vector2i(7, 7), Vector2i(7, 7))
	_check(failures, p5 == [Vector2i(7, 7)], "起点终点相同返回单点")

	return failures


func _check(failures: Array[String], cond: bool, msg: String) -> void:
	if not cond:
		failures.append("SpatialGridService: " + msg)
