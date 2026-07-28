class_name MapCellState
extends RefCounted

var runtime_id: int = 0
var definition_id: StringName = &""
var display_name: String = ""
var x: int = 0
var y: int = 0
var abundance: StringName = &"normal"
var owner_organization_runtime_id: int = 0
var location_runtime_ids: Array[int] = []


func coordinate_key() -> String:
	return "%d,%d" % [x, y]


func to_canonical_dict() -> Dictionary:
	var locations := location_runtime_ids.duplicate()
	locations.sort()
	return {
		"abundance": String(abundance),
		"definition_id": String(definition_id),
		"display_name": display_name,
		"location_runtime_ids": locations,
		"owner_organization_runtime_id": owner_organization_runtime_id,
		"runtime_id": runtime_id,
		"x": x,
		"y": y,
	}
