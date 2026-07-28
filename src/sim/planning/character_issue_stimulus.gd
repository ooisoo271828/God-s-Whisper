class_name CharacterIssueStimulus
extends RefCounted

var issue_type_id: StringName = &""
var category: StringName = &""
var source_kind: StringName = &""
var source_runtime_id: int = 0
var subject_kind: StringName = &"character"
var subject_runtime_id: int = 0
var related_goal_runtime_id: int = 0
var related_commitment_runtime_id: int = 0
var priority_tier: StringName = &"free"
var deadline_sim_tick: int = -1
var required_planning_depth: StringName = &"continue_existing"
var replanning_pressure_delta: int = 0
var source_event_id: int = 0
var evidence: Dictionary = {}
var reason_code: StringName = &""
