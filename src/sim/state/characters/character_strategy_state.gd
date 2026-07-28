class_name CharacterStrategyState
extends RefCounted

const ALLOWED_STATUSES: Array[StringName] = [&"active", &"waiting", &"completed", &"invalid", &"replaced"]

var runtime_id: int = 0
var definition_id: StringName = &""
var bottleneck_runtime_id: int = 0
var source_issue_runtime_id: int = 0
var related_goal_runtime_id: int = 0
var status: StringName = &"active"
var selected_score: int = 0
var continuity_bonus: int = 0
var selected_sim_tick: int = 0
var revision: int = 1


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or definition_id.is_empty() or bottleneck_runtime_id <= 0 or source_issue_runtime_id <= 0:
		errors.append("%s策略必须有运行ID、定义ID、瓶颈和来源议题。" % context)
	if not ALLOWED_STATUSES.has(status):
		errors.append("%s策略状态非法：%s。" % [context, status])
	if selected_sim_tick < 0 or revision <= 0:
		errors.append("%s策略时刻或修订号非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"bottleneck_runtime_id": bottleneck_runtime_id,
		"continuity_bonus": continuity_bonus,
		"definition_id": String(definition_id),
		"related_goal_runtime_id": related_goal_runtime_id,
		"revision": revision,
		"runtime_id": runtime_id,
		"selected_score": selected_score,
		"selected_sim_tick": selected_sim_tick,
		"source_issue_runtime_id": source_issue_runtime_id,
		"status": String(status),
	}
