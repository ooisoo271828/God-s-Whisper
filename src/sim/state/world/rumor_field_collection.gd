class_name RumorFieldCollection
extends RefCounted

const RUMOR_FIELD_SCRIPT := preload("res://src/sim/state/world/rumor_field_state.gd")

var _by_location_id: Dictionary = {}


func get_or_create_field(location_runtime_id: int) -> Variant:
	if not _by_location_id.has(location_runtime_id):
		_by_location_id[location_runtime_id] = RUMOR_FIELD_SCRIPT.new(location_runtime_id)
	return _by_location_id[location_runtime_id]


func get_field(location_runtime_id: int) -> Variant:
	return _by_location_id.get(location_runtime_id)


func get_all_fields() -> Array:
	var result: Array = []
	for field: Variant in _by_location_id.values():
		result.append(field)
	return result


func expire_all(sim_tick: int) -> void:
	for field: Variant in _by_location_id.values():
		field.expire_before(sim_tick)


func to_canonical_array() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var location_ids: Array = _by_location_id.keys()
	location_ids.sort()
	for location_id: Variant in location_ids:
		result.append((_by_location_id[location_id] as Variant).to_canonical_dict())
	return result
