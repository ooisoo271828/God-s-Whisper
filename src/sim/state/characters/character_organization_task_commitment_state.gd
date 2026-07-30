class_name CharacterOrganizationTaskCommitmentState
extends RefCounted

const ALLOWED_RESPONSES: Array[StringName] = [&"accepted", &"negotiating", &"delayed", &"rejected", &"ignored", &"evading"]
const ALLOWED_STANCES: Array[StringName] = [&"best_effort", &"minimum_compliance", &"passive_delay", &"sabotage"]
const ALLOWED_STAGES: Array[StringName] = [&"travel_to_pickup", &"pickup", &"return_to_target", &"deliver", &"completed", &"failed"]
const ALLOWED_STATUSES: Array[StringName] = [&"active", &"fulfilled", &"released", &"violated"]

var runtime_id: int = 0
var organization_task_runtime_id: int = 0
var participant_slot_runtime_id: int = 0
var character_runtime_id: int = 0
var response: StringName = &"accepted"
var execution_stance: StringName = &"best_effort"
var stage: StringName = &"travel_to_pickup"
var status: StringName = &"active"
var accepted_sim_tick: int = 0
var stance_selected_sim_tick: int = 0
var picked_up_sim_tick: int = -1
var delivered_sim_tick: int = -1
var revision: int = 1
var last_result_code: StringName = &""


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or organization_task_runtime_id <= 0 or participant_slot_runtime_id <= 0 or character_runtime_id <= 0:
		errors.append("%s任务承诺身份、任务、席位或人物非法。" % context)
	if not ALLOWED_RESPONSES.has(response) or not ALLOWED_STANCES.has(execution_stance):
		errors.append("%s任务回应或执行立场非法。" % context)
	if not ALLOWED_STAGES.has(stage) or not ALLOWED_STATUSES.has(status):
		errors.append("%s任务承诺阶段或状态非法。" % context)
	if accepted_sim_tick < 0 or stance_selected_sim_tick < accepted_sim_tick or revision <= 0:
		errors.append("%s任务承诺时刻或修订号非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"accepted_sim_tick": accepted_sim_tick,
		"character_runtime_id": character_runtime_id,
		"delivered_sim_tick": delivered_sim_tick,
		"execution_stance": String(execution_stance),
		"last_result_code": String(last_result_code),
		"organization_task_runtime_id": organization_task_runtime_id,
		"participant_slot_runtime_id": participant_slot_runtime_id,
		"picked_up_sim_tick": picked_up_sim_tick,
		"response": String(response),
		"revision": revision,
		"runtime_id": runtime_id,
		"stage": String(stage),
		"stance_selected_sim_tick": stance_selected_sim_tick,
		"status": String(status),
	}
