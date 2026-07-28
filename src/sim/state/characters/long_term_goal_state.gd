class_name LongTermGoalState
extends RefCounted

const ALLOWED_AXIS_RELATIONSHIPS: Array[StringName] = [&"supports", &"independent", &"conflicts"]
const ALLOWED_STATUSES: Array[StringName] = [
	&"candidate", &"held", &"primary_active", &"secondary_active", &"waiting",
	&"paused", &"observing", &"completed", &"failed", &"abandoned",
]

var runtime_id: int = 0
var goal_type_definition_id: StringName = &""
var source_kind: StringName = &"life_axis"
var axis_relationship: StringName = &"supports"
var status: StringName = &"held"
var target_definition_id: StringName = &""
var created_sim_tick: int = 0


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or goal_type_definition_id.is_empty():
		errors.append("%s长期目标必须有运行ID和类型定义ID。" % context)
	if not ALLOWED_AXIS_RELATIONSHIPS.has(axis_relationship):
		errors.append("%s长期目标与主轴关系非法：%s。" % [context, axis_relationship])
	if not ALLOWED_STATUSES.has(status):
		errors.append("%s长期目标状态非法：%s。" % [context, status])
	if created_sim_tick < 0:
		errors.append("%s长期目标创建时刻不得为负。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"axis_relationship": String(axis_relationship),
		"created_sim_tick": created_sim_tick,
		"goal_type_definition_id": String(goal_type_definition_id),
		"runtime_id": runtime_id,
		"source_kind": String(source_kind),
		"status": String(status),
		"target_definition_id": String(target_definition_id),
	}
