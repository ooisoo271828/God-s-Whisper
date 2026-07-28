class_name StableOrderKey
extends RefCounted

var due_sim_tick: int = 0
var simulation_phase_priority: int = 0
var event_type_priority: int = 0
var source_runtime_id: int = 0
var creation_sequence: int = 0


func is_before(other: StableOrderKey) -> bool:
	if due_sim_tick != other.due_sim_tick:
		return due_sim_tick < other.due_sim_tick
	if simulation_phase_priority != other.simulation_phase_priority:
		return simulation_phase_priority < other.simulation_phase_priority
	if event_type_priority != other.event_type_priority:
		return event_type_priority < other.event_type_priority
	if source_runtime_id != other.source_runtime_id:
		return source_runtime_id < other.source_runtime_id
	return creation_sequence < other.creation_sequence


func to_canonical_dict() -> Dictionary:
	return {
		"creation_sequence": creation_sequence,
		"due_sim_tick": due_sim_tick,
		"event_type_priority": event_type_priority,
		"simulation_phase_priority": simulation_phase_priority,
		"source_runtime_id": source_runtime_id,
	}
