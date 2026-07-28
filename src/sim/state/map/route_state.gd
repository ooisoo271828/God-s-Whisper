class_name RouteState
extends RefCounted

var runtime_id: int = 0
var definition_id: StringName = &""
var from_location_runtime_id: int = 0
var to_location_runtime_id: int = 0
var distance: int = 0
var is_bidirectional: bool = true


func endpoint_key() -> String:
	if is_bidirectional:
		return "%d:%d" % [
			mini(from_location_runtime_id, to_location_runtime_id),
			maxi(from_location_runtime_id, to_location_runtime_id),
		]
	return "%d>%d" % [from_location_runtime_id, to_location_runtime_id]


func to_canonical_dict() -> Dictionary:
	return {
		"definition_id": String(definition_id),
		"distance": distance,
		"from_location_runtime_id": from_location_runtime_id,
		"is_bidirectional": is_bidirectional,
		"runtime_id": runtime_id,
		"to_location_runtime_id": to_location_runtime_id,
	}
