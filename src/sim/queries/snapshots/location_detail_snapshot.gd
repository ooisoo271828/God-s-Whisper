class_name LocationDetailSnapshot
extends RefCounted

var runtime_id: int = 0
var definition_id: StringName = &""
var display_name: String = ""
var location_type: StringName = &""
var cell_runtime_id: int = 0
var cell_display_name: String = ""
var is_primary: bool = false
var content_tags: Array[StringName] = []
var adjacent_routes: Array[Dictionary] = []
var characters: Array[Dictionary] = []
var dropped_items: Array[Dictionary] = []
