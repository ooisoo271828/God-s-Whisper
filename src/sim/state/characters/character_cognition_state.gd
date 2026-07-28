class_name CharacterCognitionState
extends RefCounted

var version: int = 1
var known_character_runtime_ids: Array[int] = []
var known_cell_runtime_ids: Array[int] = []
var known_location_runtime_ids: Array[int] = []
var known_route_runtime_ids: Array[int] = []
var known_organization_runtime_ids: Array[int] = []


func add_known_character(runtime_id: int) -> void:
	_add_unique(known_character_runtime_ids, runtime_id)


func add_known_cell(runtime_id: int) -> void:
	_add_unique(known_cell_runtime_ids, runtime_id)


func add_known_location(runtime_id: int) -> void:
	_add_unique(known_location_runtime_ids, runtime_id)


func add_known_route(runtime_id: int) -> void:
	_add_unique(known_route_runtime_ids, runtime_id)


func add_known_organization(runtime_id: int) -> void:
	_add_unique(known_organization_runtime_ids, runtime_id)


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if version <= 0:
		errors.append("%s认知版本必须为正整数。" % context)
	for values: Array[int] in [
		known_character_runtime_ids, known_cell_runtime_ids, known_location_runtime_ids,
		known_route_runtime_ids, known_organization_runtime_ids,
	]:
		var seen: Dictionary = {}
		for runtime_id: int in values:
			if runtime_id <= 0 or seen.has(runtime_id):
				errors.append("%s认知集合包含非法或重复运行ID。" % context)
				break
			seen[runtime_id] = true
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"known_cell_runtime_ids": _sorted_copy(known_cell_runtime_ids),
		"known_character_runtime_ids": _sorted_copy(known_character_runtime_ids),
		"known_location_runtime_ids": _sorted_copy(known_location_runtime_ids),
		"known_organization_runtime_ids": _sorted_copy(known_organization_runtime_ids),
		"known_route_runtime_ids": _sorted_copy(known_route_runtime_ids),
		"version": version,
	}


func _add_unique(values: Array[int], runtime_id: int) -> void:
	if runtime_id > 0 and not values.has(runtime_id):
		values.append(runtime_id)


func _sorted_copy(values: Array[int]) -> Array[int]:
	var result: Array[int] = values.duplicate()
	result.sort()
	return result
