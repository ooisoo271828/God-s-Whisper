class_name OrganizationState
extends RefCounted

var runtime_id: int = 0
var definition_id: StringName = &""
var display_name: String = ""
var manager_character_runtime_id: int = 0
var base_location_runtime_id: int = 0
var territory_cell_runtime_ids: Array[int] = []
var member_character_runtime_ids: Array[int] = []
var resources: Dictionary = {}


func to_canonical_dict() -> Dictionary:
	var territory := territory_cell_runtime_ids.duplicate()
	territory.sort()
	var members := member_character_runtime_ids.duplicate()
	members.sort()
	return {
		"base_location_runtime_id": base_location_runtime_id,
		"definition_id": String(definition_id),
		"display_name": display_name,
		"manager_character_runtime_id": manager_character_runtime_id,
		"member_character_runtime_ids": members,
		"resources": resources.duplicate(true),
		"runtime_id": runtime_id,
		"territory_cell_runtime_ids": territory,
	}
