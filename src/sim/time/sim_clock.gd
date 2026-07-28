class_name SimClock
extends RefCounted

var _absolute_sim_tick: int = 0

var absolute_sim_tick: int:
	get:
		return _absolute_sim_tick


func reset() -> void:
	_absolute_sim_tick = 0


func advance_by(delta_sim_ticks: int) -> bool:
	if delta_sim_ticks < 0:
		return false
	if delta_sim_ticks > 0 and _absolute_sim_tick > 9223372036854775807 - delta_sim_ticks:
		return false
	_absolute_sim_tick += delta_sim_ticks
	return true
