class_name MapState
extends RefCounted

var width: int = 0
var height: int = 0
var _cells_by_runtime_id: Dictionary = {}
var _cell_runtime_id_by_definition_id: Dictionary = {}
var _cell_runtime_id_by_coordinate: Dictionary = {}
var _locations_by_runtime_id: Dictionary = {}
var _location_runtime_id_by_definition_id: Dictionary = {}
var _routes_by_runtime_id: Dictionary = {}
var _route_runtime_id_by_definition_id: Dictionary = {}
var _route_runtime_id_by_endpoint: Dictionary = {}
## 6B.3 有界候选查询索引：亚格键 -> Array[int]（地点 runtime_id，升序）。
## 纯派生索引，不进 to_canonical_dict、不进存档；由 add_location 维护，读档后重建。
var _location_runtime_ids_by_subgrid: Dictionary = {}

const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")


func add_cell(cell: Variant) -> bool:
	if cell == null or cell.runtime_id <= 0 or cell.definition_id.is_empty():
		return false
	if _cells_by_runtime_id.has(cell.runtime_id) or _cell_runtime_id_by_definition_id.has(cell.definition_id):
		return false
	var coordinate: String = cell.coordinate_key()
	if _cell_runtime_id_by_coordinate.has(coordinate):
		return false
	_cells_by_runtime_id[cell.runtime_id] = cell
	_cell_runtime_id_by_definition_id[cell.definition_id] = cell.runtime_id
	_cell_runtime_id_by_coordinate[coordinate] = cell.runtime_id
	return true


func add_location(location: Variant) -> bool:
	if location == null or location.runtime_id <= 0 or location.definition_id.is_empty():
		return false
	if not _cells_by_runtime_id.has(location.cell_runtime_id):
		return false
	if _locations_by_runtime_id.has(location.runtime_id) or _location_runtime_id_by_definition_id.has(location.definition_id):
		return false
	_locations_by_runtime_id[location.runtime_id] = location
	_location_runtime_id_by_definition_id[location.definition_id] = location.runtime_id
	var cell: Variant = _cells_by_runtime_id[location.cell_runtime_id]
	cell.location_runtime_ids.append(location.runtime_id)
	_index_location_subgrid(location)
	return true


func _index_location_subgrid(location: Variant) -> void:
	var key: String = SGS.subgrid_key(int(location.subgrid_x), int(location.subgrid_y))
	var bucket: Array = _location_runtime_ids_by_subgrid.get(key, [])
	if not bucket.has(location.runtime_id):
		bucket.append(location.runtime_id)
		bucket.sort()
	_location_runtime_ids_by_subgrid[key] = bucket


## 节点经济：枯竭点异位置生——仅迁移亚格坐标与宏格归属，不增删地点。
## 返回是否成功；失败（目标格被占用/无主格）保持原位。
func relocate_location(location_runtime_id: int, cell_runtime_id: int, subgrid_x: int, subgrid_y: int) -> bool:
	var location: Variant = _locations_by_runtime_id.get(location_runtime_id)
	if location == null or not _cells_by_runtime_id.has(cell_runtime_id):
		return false
	if not SGS.is_valid_subgrid(subgrid_x, subgrid_y):
		return false
	# 目标亚格被其他地点占用则拒绝（保持每格唯一性语义）。
	var existing: Array = _location_runtime_ids_by_subgrid.get(SGS.subgrid_key(subgrid_x, subgrid_y), [])
	if not existing.is_empty():
		return false
	# 从旧宏格与旧亚格索引摘除。
	var old_cell: Variant = _cells_by_runtime_id.get(location.cell_runtime_id)
	if old_cell != null:
		old_cell.location_runtime_ids.erase(location_runtime_id)
	var old_key: String = SGS.subgrid_key(int(location.subgrid_x), int(location.subgrid_y))
	if _location_runtime_ids_by_subgrid.has(old_key):
		_location_runtime_ids_by_subgrid[old_key].erase(location_runtime_id)
	# 迁入新宏格与新亚格。
	location.cell_runtime_id = cell_runtime_id
	location.subgrid_x = subgrid_x
	location.subgrid_y = subgrid_y
	var new_cell: Variant = _cells_by_runtime_id[cell_runtime_id]
	new_cell.location_runtime_ids.append(location_runtime_id)
	_index_location_subgrid(location)
	return true


## 读档/批量改坐标后重建派生索引（幂等）。
func rebuild_spatial_index() -> void:
	_location_runtime_ids_by_subgrid.clear()
	var ids: Array[int] = []
	for raw_id: Variant in _locations_by_runtime_id.keys():
		ids.append(int(raw_id))
	ids.sort()
	for runtime_id: int in ids:
		_index_location_subgrid(_locations_by_runtime_id[runtime_id])


func add_route(route: Variant) -> bool:
	if route == null or route.runtime_id <= 0 or route.definition_id.is_empty() or route.distance <= 0:
		return false
	if route.from_location_runtime_id == route.to_location_runtime_id:
		return false
	if not _locations_by_runtime_id.has(route.from_location_runtime_id) or not _locations_by_runtime_id.has(route.to_location_runtime_id):
		return false
	if _routes_by_runtime_id.has(route.runtime_id) or _route_runtime_id_by_definition_id.has(route.definition_id):
		return false
	var endpoints: String = route.endpoint_key()
	if _route_runtime_id_by_endpoint.has(endpoints):
		return false
	_routes_by_runtime_id[route.runtime_id] = route
	_route_runtime_id_by_definition_id[route.definition_id] = route.runtime_id
	_route_runtime_id_by_endpoint[endpoints] = route.runtime_id
	var from_location: Variant = _locations_by_runtime_id[route.from_location_runtime_id]
	var to_location: Variant = _locations_by_runtime_id[route.to_location_runtime_id]
	from_location.route_runtime_ids.append(route.runtime_id)
	to_location.route_runtime_ids.append(route.runtime_id)
	return true


func get_cell(runtime_id: int) -> Variant:
	return _cells_by_runtime_id.get(runtime_id)


func get_cell_by_definition_id(definition_id: StringName) -> Variant:
	return get_cell(int(_cell_runtime_id_by_definition_id.get(definition_id, 0)))


func get_cell_by_coordinate(x: int, y: int) -> Variant:
	return get_cell(int(_cell_runtime_id_by_coordinate.get("%d,%d" % [x, y], 0)))


func get_location(runtime_id: int) -> Variant:
	return _locations_by_runtime_id.get(runtime_id)


func get_location_by_definition_id(definition_id: StringName) -> Variant:
	return get_location(int(_location_runtime_id_by_definition_id.get(definition_id, 0)))


func get_route(runtime_id: int) -> Variant:
	return _routes_by_runtime_id.get(runtime_id)


func get_route_by_definition_id(definition_id: StringName) -> Variant:
	return get_route(int(_route_runtime_id_by_definition_id.get(definition_id, 0)))


func get_cell_count() -> int:
	return _cells_by_runtime_id.size()


func get_location_count() -> int:
	return _locations_by_runtime_id.size()


## 返回全部地点 runtime_id（升序）。用于全图枚举（如节点再生产出）。
func get_all_location_runtime_ids() -> Array[int]:
	var ids: Array[int] = []
	for raw_id: Variant in _locations_by_runtime_id.keys():
		ids.append(int(raw_id))
	ids.sort()
	return ids


func get_route_count() -> int:
	return _routes_by_runtime_id.size()


func has_cell(runtime_id: int) -> bool:
	return _cells_by_runtime_id.has(runtime_id)


func has_location(runtime_id: int) -> bool:
	return _locations_by_runtime_id.has(runtime_id)


# ----------------------------------------------------------------------------
# 6B.3 有界候选查询：以亚格半径圈定候选，而不是遍历全部地点。
# 全部返回值按 runtime_id 升序，保证决策枚举顺序确定。
# ----------------------------------------------------------------------------
## 指定亚格上的地点（同一亚格可并存多个地点）。
func get_location_ids_at_subgrid(ax: int, ay: int) -> Array[int]:
	var out: Array[int] = []
	for raw_id: Variant in _location_runtime_ids_by_subgrid.get(SGS.subgrid_key(ax, ay), []):
		out.append(int(raw_id))
	return out


## 半径内的候选地点 runtime_id（默认曼哈顿度量，与 can_interact/can_perceive 同口径）。
## location_types 为空表示不过滤；非空时只保留匹配类型。
func find_location_ids_within_radius(cx: int, cy: int, radius: int, location_types: Array[StringName] = [], metric: String = "manhattan") -> Array[int]:
	var out: Array[int] = []
	for coord: Vector2i in SGS.subgrids_within_radius(cx, cy, radius, metric):
		for runtime_id: int in get_location_ids_at_subgrid(coord.x, coord.y):
			if not location_types.is_empty():
				var location: Variant = _locations_by_runtime_id.get(runtime_id)
				if location == null or not location_types.has(location.location_type):
					continue
			out.append(runtime_id)
	out.sort()
	return out


## 逐步放大半径直到凑够 limit 个候选或触顶，按"亚格距离当量升序、并列按 runtime_id 升序"排序。
## 用于"就近找一个资源点/挑战点"，避免一上来就全图扫描；触顶仍不足则返回已找到的部分。
func find_nearest_location_ids(cx: int, cy: int, limit: int, location_types: Array[StringName] = [], max_radius: int = SGS.SUBGRID_GRID) -> Array[int]:
	var out: Array[int] = []
	if limit <= 0:
		return out
	var radius: int = 2
	var found: Array[int] = []
	while true:
		found = find_location_ids_within_radius(cx, cy, radius, location_types)
		if found.size() >= limit or radius >= max_radius:
			break
		radius = mini(radius * 2, max_radius)
	var ranked: Array = []
	for runtime_id: int in found:
		var location: Variant = _locations_by_runtime_id[runtime_id]
		ranked.append([SGS.path_distance_subgrid(cx, cy, int(location.subgrid_x), int(location.subgrid_y)), runtime_id])
	ranked.sort_custom(func(a: Array, b: Array) -> bool:
		if a[0] != b[0]:
			return a[0] < b[0]
		return a[1] < b[1]
	)
	for i in range(mini(limit, ranked.size())):
		out.append(int(ranked[i][1]))
	return out


func move_character_between_locations(character_runtime_id: int, from_location_runtime_id: int, to_location_runtime_id: int) -> bool:
	var from_location: Variant = get_location(from_location_runtime_id)
	var to_location: Variant = get_location(to_location_runtime_id)
	if from_location == null or to_location == null or not from_location.character_runtime_ids.has(character_runtime_id):
		return false
	if from_location_runtime_id == to_location_runtime_id:
		return true
	from_location.character_runtime_ids.erase(character_runtime_id)
	if not to_location.character_runtime_ids.has(character_runtime_id):
		to_location.character_runtime_ids.append(character_runtime_id)
	return true


func validate_invariants() -> Array[String]:
	var errors: Array[String] = []
	for location: Variant in _locations_by_runtime_id.values():
		if not _cells_by_runtime_id.has(location.cell_runtime_id):
			errors.append("地点%d引用了不存在的格子%d。" % [location.runtime_id, location.cell_runtime_id])
	for route: Variant in _routes_by_runtime_id.values():
		if not _locations_by_runtime_id.has(route.from_location_runtime_id):
			errors.append("路线%d起点不存在。" % route.runtime_id)
		if not _locations_by_runtime_id.has(route.to_location_runtime_id):
			errors.append("路线%d终点不存在。" % route.runtime_id)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"cells": _canonical_values(_cells_by_runtime_id),
		"height": height,
		"locations": _canonical_values(_locations_by_runtime_id),
		"routes": _canonical_values(_routes_by_runtime_id),
		"width": width,
	}


func _canonical_values(source: Dictionary) -> Array[Dictionary]:
	var ids: Array[int] = []
	for raw_id: Variant in source.keys():
		ids.append(int(raw_id))
	ids.sort()
	var result: Array[Dictionary] = []
	for runtime_id: int in ids:
		result.append(source[runtime_id].to_canonical_dict())
	return result
