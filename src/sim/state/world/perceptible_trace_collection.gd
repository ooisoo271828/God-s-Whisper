class_name PerceptibleTraceCollection
extends RefCounted

const TRACE_SCRIPT := preload("res://src/sim/state/world/perceptible_trace_state.gd")

var _by_runtime_id: Dictionary = {}


func add(trace: Variant) -> bool:
	if trace == null or trace.runtime_id <= 0 or _by_runtime_id.has(trace.runtime_id):
		return false
	if not trace.validate("世界感知点").is_empty():
		return false
	_by_runtime_id[trace.runtime_id] = trace
	return true


func get_trace(runtime_id: int) -> Variant:
	return _by_runtime_id.get(runtime_id)


func get_traces_at_location(location_runtime_id: int) -> Array:
	var result: Array = []
	for trace: Variant in _by_runtime_id.values():
		if trace.location_runtime_id == location_runtime_id:
			result.append(trace)
	return result


func get_runtime_ids() -> Array[int]:
	var result: Array[int] = []
	for raw_id: Variant in _by_runtime_id.keys():
		result.append(int(raw_id))
	result.sort()
	return result


func expire_before(sim_tick: int) -> void:
	var expired: Array[Variant] = []
	for trace: Variant in _by_runtime_id.values():
		if sim_tick > int(trace.expires_sim_tick):
			expired.append(trace)
	for trace: Variant in expired:
		_by_runtime_id.erase(int(trace.runtime_id))


func to_canonical_array() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for runtime_id: int in get_runtime_ids():
		var trace: Variant = _by_runtime_id[runtime_id]
		result.append(trace.to_canonical_dict())
	return result


func clear() -> void:
	_by_runtime_id.clear()
