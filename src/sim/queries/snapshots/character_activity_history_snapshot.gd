class_name CharacterActivityHistorySnapshot
extends RefCounted

var character_runtime_id: int = 0
var character_display_name: String = ""
var is_focus_character: bool = false
var requested_months: int = 12
var cutoff_sim_tick: int = 0
var entries: Array[Dictionary] = []

