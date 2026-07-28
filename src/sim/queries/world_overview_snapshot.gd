class_name WorldOverviewSnapshot
extends RefCounted

var status: StringName = &"UNINITIALIZED"
var absolute_sim_tick: int = 0
var world_seed: int = 0
var project_version: String = "-"
var rules_version: String = "-"
var calendar_date: LunarDateSnapshot
var calendar_display: String = "-"
var data_version: String = "-"
var data_manifest_hash: String = ""
var calendar_profile_id: StringName = &""
var calendar_profile_version: int = 0
var next_runtime_id: int = 0
var random_algorithm_version: StringName = &""
var random_stream_count: int = 0
var event_count: int = 0
var last_event_id: int = 0
var state_hash: String = ""
var state_hash_schema_version: String = ""
var log_lines: PackedStringArray = PackedStringArray()
