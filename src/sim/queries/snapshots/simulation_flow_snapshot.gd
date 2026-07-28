class_name SimulationFlowSnapshot
extends RefCounted

var month_index: int = 0
var month_start_sim_tick: int = 0
var next_month_sim_tick: int = 0
var phase_index: int = 0
var phase_id: StringName = &"not_started"
var status: StringName = &"idle"
var state_version: int = 0
var last_error_code: StringName = &""
var is_running_continuously: bool = false
var display_speed: StringName = &"normal"
var next_key_moment: Dictionary = {}
