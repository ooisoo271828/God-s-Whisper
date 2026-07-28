class_name CharacterIssueState
extends RefCounted

const ACTIVE_STATUSES: Array[StringName] = [&"new", &"in_progress", &"deferred"]
const ALLOWED_STATUSES: Array[StringName] = [
	&"new", &"in_progress", &"deferred", &"resolved", &"invalid", &"expired",
]
const ALLOWED_PRIORITIES: Array[StringName] = [&"emergency", &"critical_timed", &"planned", &"free"]
const ALLOWED_PLANNING_DEPTHS: Array[StringName] = [&"continue_existing", &"local_repair", &"deep_replan"]

var runtime_id: int = 0
var merge_key: String = ""
var issue_type_id: StringName = &""
var category: StringName = &""
var source_kind: StringName = &""
var source_runtime_id: int = 0
var subject_kind: StringName = &"character"
var subject_runtime_id: int = 0
var related_goal_runtime_id: int = 0
var related_commitment_runtime_id: int = 0
var priority_tier: StringName = &"free"
var status: StringName = &"new"
var first_seen_sim_tick: int = 0
var last_seen_sim_tick: int = 0
var deadline_sim_tick: int = -1
var revision: int = 1
var occurrence_count: int = 1
var required_planning_depth: StringName = &"continue_existing"
var replanning_pressure_delta: int = 0
var source_event_ids: Array[int] = []
var evidence: Dictionary = {}
var last_reason_code: StringName = &""
var close_reason_code: StringName = &""


func is_active() -> bool:
	return ACTIVE_STATUSES.has(status)


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or merge_key.is_empty() or issue_type_id.is_empty():
		errors.append("%s议题必须有运行ID、合并键和类型。" % context)
	if not ALLOWED_PRIORITIES.has(priority_tier):
		errors.append("%s议题优先级非法：%s。" % [context, priority_tier])
	if not ALLOWED_STATUSES.has(status):
		errors.append("%s议题状态非法：%s。" % [context, status])
	if not ALLOWED_PLANNING_DEPTHS.has(required_planning_depth):
		errors.append("%s议题规划深度非法：%s。" % [context, required_planning_depth])
	if first_seen_sim_tick < 0 or last_seen_sim_tick < first_seen_sim_tick:
		errors.append("%s议题出现时刻非法。" % context)
	if deadline_sim_tick < -1 or revision <= 0 or occurrence_count <= 0:
		errors.append("%s议题期限、修订号或出现次数非法。" % context)
	if replanning_pressure_delta < 0:
		errors.append("%s议题重规划压力增量不得为负。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	var event_ids: Array[int] = source_event_ids.duplicate()
	event_ids.sort()
	return {
		"category": String(category),
		"close_reason_code": String(close_reason_code),
		"deadline_sim_tick": deadline_sim_tick,
		"evidence": evidence.duplicate(true),
		"first_seen_sim_tick": first_seen_sim_tick,
		"issue_type_id": String(issue_type_id),
		"last_reason_code": String(last_reason_code),
		"last_seen_sim_tick": last_seen_sim_tick,
		"merge_key": merge_key,
		"occurrence_count": occurrence_count,
		"priority_tier": String(priority_tier),
		"related_commitment_runtime_id": related_commitment_runtime_id,
		"related_goal_runtime_id": related_goal_runtime_id,
		"replanning_pressure_delta": replanning_pressure_delta,
		"required_planning_depth": String(required_planning_depth),
		"revision": revision,
		"runtime_id": runtime_id,
		"source_event_ids": event_ids,
		"source_kind": String(source_kind),
		"source_runtime_id": source_runtime_id,
		"status": String(status),
		"subject_kind": String(subject_kind),
		"subject_runtime_id": subject_runtime_id,
	}
