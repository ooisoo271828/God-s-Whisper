class_name CalendarYearDefinition
extends RefCounted

var year_index: int = 0
var heavenly_stem: String = ""
var earthly_branch: String = ""
var ganzhi: String = ""
var declared_month_count: int = 0
var total_day_count: int = 0
var start_day_in_cycle: int = 0
var months: Array[CalendarMonthDefinition] = []
