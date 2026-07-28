class_name SimulationFlowState
extends RefCounted

var month_index: int = 0
var month_start_sim_tick: int = 0
var next_month_sim_tick: int = 0
var phase_index: int = 0
var phase_id: StringName = &"not_started"
var status: StringName = &"idle"
var state_version: int = 0
var last_error_code: StringName = &""


func to_canonical_dict() -> Dictionary:
	return {
		"month_index": month_index,
		"month_start_sim_tick": month_start_sim_tick,
		"next_month_sim_tick": next_month_sim_tick,
		"last_error_code": String(last_error_code),
		"phase_id": String(phase_id),
		"phase_index": phase_index,
		"state_version": state_version,
		"status": String(status),
	}
