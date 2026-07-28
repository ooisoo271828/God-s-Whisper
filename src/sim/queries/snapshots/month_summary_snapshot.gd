class_name MonthSummarySnapshot
extends RefCounted

var month_index: int = 0
var status: StringName = &"not_started"
var start_sim_tick: int = 0
var end_sim_tick: int = 0
var event_count: int = 0
var error_count: int = 0
var phase_results: Array[Dictionary] = []
