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
var storage_location_runtime_id: int = 0
var production_last_settled_sim_tick: int = 0
var immortal_rice_remainder: int = 0
var immortal_qi_remainder: int = 0
var item_production_progress_ticks: int = 0
var ownership_changed_sim_tick: int = -1
var ownership_source_event_id: int = 0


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
		"ownership_changed_sim_tick": ownership_changed_sim_tick,
		"ownership_source_event_id": ownership_source_event_id,
		"production_last_settled_sim_tick": production_last_settled_sim_tick,
		"immortal_qi_remainder": immortal_qi_remainder,
		"immortal_rice_remainder": immortal_rice_remainder,
		"item_production_progress_ticks": item_production_progress_ticks,
		"runtime_id": runtime_id,
		"storage_location_runtime_id": storage_location_runtime_id,
		"x": x,
		"y": y,
	}
