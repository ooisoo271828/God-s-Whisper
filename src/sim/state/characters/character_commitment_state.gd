class_name CharacterCommitmentState
extends RefCounted

const ALLOWED_STATUSES: Array[StringName] = [&"active", &"fulfilled", &"released", &"violated"]

var runtime_id: int = 0
var strategy_runtime_id: int = 0
var plan_step_runtime_id: int = 0
var reservation_key: StringName = &"foreground_time"
var reserved_amount: int = 0
var period_start_sim_tick: int = 0
var period_end_sim_tick: int = 0
var status: StringName = &"active"
var revision: int = 1


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or strategy_runtime_id <= 0 or plan_step_runtime_id <= 0 or reservation_key.is_empty():
		errors.append("%s承诺必须有运行ID、策略、步骤和预留键。" % context)
	if reserved_amount < 0 or period_start_sim_tick < 0 or period_end_sim_tick < period_start_sim_tick:
		errors.append("%s承诺预留数量或区间非法。" % context)
	if not ALLOWED_STATUSES.has(status) or revision <= 0:
		errors.append("%s承诺状态或修订号非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"period_end_sim_tick": period_end_sim_tick,
		"period_start_sim_tick": period_start_sim_tick,
		"plan_step_runtime_id": plan_step_runtime_id,
		"reservation_key": String(reservation_key),
		"reserved_amount": reserved_amount,
		"revision": revision,
		"runtime_id": runtime_id,
		"status": String(status),
		"strategy_runtime_id": strategy_runtime_id,
	}
