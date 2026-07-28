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
	return true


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


func get_route_count() -> int:
	return _routes_by_runtime_id.size()


func has_cell(runtime_id: int) -> bool:
	return _cells_by_runtime_id.has(runtime_id)


func has_location(runtime_id: int) -> bool:
	return _locations_by_runtime_id.has(runtime_id)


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
