class_name CharacterState
extends RefCounted

const VITAL_STATE_SCRIPT := preload("res://src/sim/state/characters/character_vital_state.gd")
const CULTIVATION_STATE_SCRIPT := preload("res://src/sim/state/characters/character_cultivation_state.gd")
const LIVELIHOOD_STATE_SCRIPT := preload("res://src/sim/state/characters/character_livelihood_state.gd")
const KNOWLEDGE_STATE_SCRIPT := preload("res://src/sim/state/characters/character_knowledge_state.gd")
const COMBAT_STATE_SCRIPT := preload("res://src/sim/state/characters/character_combat_state.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")

var runtime_id: int = 0
var definition_id: StringName = &""
var display_name: String = ""
var birth_year: int = 0
var birth_month: int = 1
var birth_is_leap_month: bool = false
var birth_day: int = 1
var path_definition_id: StringName = &""
var realm_definition_id: StringName = &""
var life_state: StringName = &"alive"
var cell_runtime_id: int = 0
var location_runtime_id: int = 0
var subgrid_x: int = 0   # 6B：权威亚格坐标（人物可在任意亚格停留）
var subgrid_y: int = 0
var organization_runtime_id: int = 0
var is_focus_character: bool = false
var died_sim_tick: int = -1
var death_cause_code: StringName = &""
var death_source_event_id: int = 0
var murdered_by_runtime_id: int = 0  # 战斗致死的凶手（复仇种子）
var estate_settled: bool = false
var decision_state
var vital_state
var cultivation_state
var livelihood_state
var knowledge_state
var combat_state


func _init() -> void:
	vital_state = VITAL_STATE_SCRIPT.new()
	cultivation_state = CULTIVATION_STATE_SCRIPT.new()
	livelihood_state = LIVELIHOOD_STATE_SCRIPT.new()
	knowledge_state = KNOWLEDGE_STATE_SCRIPT.new()
	combat_state = COMBAT_STATE_SCRIPT.new()


func macro_coord() -> Vector2i:
	return SGS.subgrid_to_macro(subgrid_x, subgrid_y)


func to_canonical_dict() -> Dictionary:
	return {
		"birth_day": birth_day,
		"birth_is_leap_month": birth_is_leap_month,
		"birth_month": birth_month,
		"birth_year": birth_year,
		"cell_runtime_id": cell_runtime_id,
		"subgrid_x": subgrid_x,
		"subgrid_y": subgrid_y,
		"cultivation_state": cultivation_state.to_canonical_dict(),
		"combat_state": combat_state.to_canonical_dict(),
		"definition_id": String(definition_id),
		"death_cause_code": String(death_cause_code),
		"death_source_event_id": death_source_event_id,
		"murdered_by_runtime_id": murdered_by_runtime_id,
		"decision_state": {} if decision_state == null else decision_state.to_canonical_dict(),
		"display_name": display_name,
		"died_sim_tick": died_sim_tick,
		"estate_settled": estate_settled,
		"is_focus_character": is_focus_character,
		"knowledge_state": {} if knowledge_state == null else knowledge_state.to_canonical_dict(),
		"life_state": String(life_state),
		"livelihood_state": livelihood_state.to_canonical_dict(),
		"location_runtime_id": location_runtime_id,
		"organization_runtime_id": organization_runtime_id,
		"path_definition_id": String(path_definition_id),
		"realm_definition_id": String(realm_definition_id),
		"runtime_id": runtime_id,
		"vital_state": vital_state.to_canonical_dict(),
	}
