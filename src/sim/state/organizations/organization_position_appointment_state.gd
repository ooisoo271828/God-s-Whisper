class_name OrganizationPositionAppointmentState
extends RefCounted

const ALLOWED_STATUSES: Array[StringName] = [&"active", &"ended", &"suspended"]

var runtime_id: int = 0
var organization_runtime_id: int = 0
var position_definition_id: StringName = &""
var holder_character_runtime_id: int = 0
var started_sim_tick: int = 0
var ended_sim_tick: int = 0
var status: StringName = &"active"
var revision: int = 1


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or organization_runtime_id <= 0 or position_definition_id.is_empty():
		errors.append("%s任职必须有运行ID、宗门和职位定义。" % context)
	if holder_character_runtime_id <= 0:
		errors.append("%s任职必须有持职人物。" % context)
	if started_sim_tick < 0 or ended_sim_tick < 0 or (ended_sim_tick > 0 and ended_sim_tick < started_sim_tick):
		errors.append("%s任职时间区间非法。" % context)
	if not ALLOWED_STATUSES.has(status) or revision <= 0:
		errors.append("%s任职状态或修订号非法。" % context)
	if status == &"ended" and ended_sim_tick <= 0:
		errors.append("%s已结束任职必须记录结束时刻。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"ended_sim_tick": ended_sim_tick,
		"holder_character_runtime_id": holder_character_runtime_id,
		"organization_runtime_id": organization_runtime_id,
		"position_definition_id": String(position_definition_id),
		"revision": revision,
		"runtime_id": runtime_id,
		"started_sim_tick": started_sim_tick,
		"status": String(status),
	}
