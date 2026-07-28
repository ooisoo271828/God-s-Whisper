class_name CharacterPlanStepState
extends RefCounted

const ALLOWED_STATUSES: Array[StringName] = [&"planned", &"ready", &"in_progress", &"completed", &"blocked", &"cancelled"]

var runtime_id: int = 0
var strategy_runtime_id: int = 0
var step_kind: StringName = &""
var desired_outcome_code: StringName = &""
var sequence_index: int = 0
var status: StringName = &"planned"
var created_sim_tick: int = 0
var revision: int = 1


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or strategy_runtime_id <= 0 or step_kind.is_empty() or desired_outcome_code.is_empty():
		errors.append("%s计划步骤必须有运行ID、策略、种类和期望结果。" % context)
	if sequence_index < 0 or not ALLOWED_STATUSES.has(status):
		errors.append("%s计划步骤顺序或状态非法。" % context)
	if created_sim_tick < 0 or revision <= 0:
		errors.append("%s计划步骤时刻或修订号非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"created_sim_tick": created_sim_tick,
		"desired_outcome_code": String(desired_outcome_code),
		"revision": revision,
		"runtime_id": runtime_id,
		"sequence_index": sequence_index,
		"status": String(status),
		"step_kind": String(step_kind),
		"strategy_runtime_id": strategy_runtime_id,
	}
