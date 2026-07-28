class_name SimulationRunController
extends RefCounted

const SPEED_INTERVALS := {
	&"slow": 1.0,
	&"normal": 0.35,
	&"fast": 0.05,
	&"instant": 0.0,
}

var _session: SimulationSession
var _is_running: bool = false
var _display_speed: StringName = &"normal"
var _elapsed_seconds: float = 0.0


func _init(session: SimulationSession) -> void:
	_session = session


func run_continuously() -> bool:
	if _session == null or not _session.is_initialized():
		return false
	var flow := _session.get_flow_control_state()
	if flow.get("status") == &"error_paused":
		return false
	_is_running = true
	_elapsed_seconds = 0.0
	return true


func pause() -> void:
	_is_running = false
	_elapsed_seconds = 0.0


func is_running_continuously() -> bool:
	return _is_running


func set_display_speed(speed_level: StringName) -> bool:
	if not SPEED_INTERVALS.has(speed_level):
		return false
	_display_speed = speed_level
	_elapsed_seconds = 0.0
	return true


func get_display_speed() -> StringName:
	return _display_speed


func update(delta_seconds: float) -> bool:
	if not _is_running or delta_seconds < 0.0:
		return false
	_elapsed_seconds += delta_seconds
	var interval: float = float(SPEED_INTERVALS[_display_speed])
	if interval > 0.0 and _elapsed_seconds < interval:
		return false
	_elapsed_seconds = 0.0
	var results := step_one_phase()
	if not _results_succeeded(results):
		pause()
	return not results.is_empty()


func step_one_phase() -> Array[CommandExecutionResult]:
	var results: Array[CommandExecutionResult] = []
	if _session == null or not _session.is_initialized():
		return results
	var flow := _session.get_flow_control_state()
	var status: StringName = flow.get("status", &"idle")
	if status == &"error_paused":
		return results
	if status == &"idle" or status == &"paused_at_month_end":
		var start_result := _session.start_month()
		results.append(start_result)
		if not start_result.is_accepted():
			return results
	var phase_result := _session.run_next_simulation_phase()
	results.append(phase_result)
	return results


func run_to_next_month_boundary() -> Array[CommandExecutionResult]:
	var results: Array[CommandExecutionResult] = []
	if _session == null or not _session.is_initialized():
		return results
	var initial_month_index: int = int(_session.get_flow_control_state().get("month_index", 0))
	var safety_count: int = 0
	while safety_count < 8:
		safety_count += 1
		var step_results := step_one_phase()
		results.append_array(step_results)
		if not _results_succeeded(step_results):
			break
		var flow := _session.get_flow_control_state()
		if int(flow.get("month_index", 0)) > initial_month_index and flow.get("status") == &"paused_at_month_end":
			break
	return results


func reset_same_seed() -> Array[String]:
	pause()
	if _session == null or not _session.is_initialized():
		return ["运行控制器没有可重置的模拟会话。"]
	var seed: int = _session.get_world_overview().world_seed
	return _session.reset(seed)


func get_next_key_moment() -> Dictionary:
	if _session == null or not _session.is_initialized():
		return {"kind": &"uninitialized"}
	var flow := _session.get_flow_control_state()
	var status: StringName = flow.get("status", &"idle")
	if status == &"error_paused":
		return {
			"error_code": flow.get("last_error_code", &"unknown_error"),
			"kind": &"error",
			"month_index": flow.get("month_index", 0),
			"phase_id": flow.get("phase_id", &"not_started"),
		}
	if status == &"in_month":
		return {
			"kind": &"phase",
			"month_index": flow.get("month_index", 0),
			"phase_id": flow.get("phase_id", &"not_started"),
			"phase_index": flow.get("phase_index", 0),
			"sim_tick": _session.get_world_overview().absolute_sim_tick,
		}
	return {
		"kind": &"month_start",
		"month_index": flow.get("month_index", 0),
		"sim_tick": _session.get_world_overview().absolute_sim_tick,
	}


func get_flow_snapshot() -> RefCounted:
	if _session == null:
		return null
	return _session.get_simulation_flow_snapshot({
		"display_speed": _display_speed,
		"is_running_continuously": _is_running,
		"next_key_moment": get_next_key_moment(),
	})


func _results_succeeded(results: Array[CommandExecutionResult]) -> bool:
	if results.is_empty():
		return false
	for result: CommandExecutionResult in results:
		if result == null or not result.is_accepted():
			return false
	return _session.get_flow_control_state().get("status") != &"error_paused"
