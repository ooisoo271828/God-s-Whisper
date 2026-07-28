class_name WorldEventFeedSnapshot
extends RefCounted

var requested_months: int = 12
var cutoff_sim_tick: int = 0
var current_month_index: int = 0
var entries: Array[Dictionary] = []
var critical_count: int = 0
var important_count: int = 0
var focus_general_count: int = 0

