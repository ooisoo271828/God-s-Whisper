class_name LocationDetailSnapshot
extends RefCounted

var runtime_id: int = 0
var definition_id: StringName = &""
var display_name: String = ""
var location_type: StringName = &""
var cell_runtime_id: int = 0
var cell_display_name: String = ""
var is_primary: bool = false
# 6B：地点锚定的权威亚格坐标（40×40 网格）
var subgrid_x: int = 0
var subgrid_y: int = 0
var macro_x: int = 0
var macro_y: int = 0
var content_tags: Array[StringName] = []
var adjacent_routes: Array[Dictionary] = []
var characters: Array[Dictionary] = []
var dropped_items: Array[Dictionary] = []
var storage_items: Array[Dictionary] = []
var cell_abundance: String = ""
var production_last_settled_sim_tick: int = 0
var immortal_rice_remainder: int = 0
var immortal_qi_remainder: int = 0
var item_production_progress_ticks: int = 0
var is_storage_location: bool = false
