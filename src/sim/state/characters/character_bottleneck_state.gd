class_name CharacterBottleneckState
extends RefCounted

const ALLOWED_STATUSES: Array[StringName] = [&"active", &"resolved", &"invalid"]

var runtime_id: int = 0
var definition_id: StringName = &""
var source_issue_runtime_id: int = 0
var related_goal_runtime_id: int = 0
var status: StringName = &"active"
var first_identified_sim_tick: int = 0
var last_confirmed_sim_tick: int = 0
var revision: int = 1


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or definition_id.is_empty() or source_issue_runtime_id <= 0:
		errors.append("%s瓶颈必须有运行ID、定义ID和来源议题。" % context)
	if not ALLOWED_STATUSES.has(status):
		errors.append("%s瓶颈状态非法：%s。" % [context, status])
	if first_identified_sim_tick < 0 or last_confirmed_sim_tick < first_identified_sim_tick or revision <= 0:
		errors.append("%s瓶颈时刻或修订号非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"definition_id": String(definition_id),
		"first_identified_sim_tick": first_identified_sim_tick,
		"last_confirmed_sim_tick": last_confirmed_sim_tick,
		"related_goal_runtime_id": related_goal_runtime_id,
		"revision": revision,
		"runtime_id": runtime_id,
		"source_issue_runtime_id": source_issue_runtime_id,
		"status": String(status),
	}
