class_name OrganizationTaskParticipantSlotState
extends RefCounted

const ALLOWED_STATUSES: Array[StringName] = [&"open", &"delivered", &"claimed", &"declined", &"closed"]
const ALLOWED_PUBLICATION_MODES: Array[StringName] = [&"assigned", &"open_recruitment"]

var runtime_id: int = 0
var organization_runtime_id: int = 0
var task_runtime_id: int = 0
var role_id: StringName = &""
var publication_mode: StringName = &"assigned"
var assigned_character_runtime_id: int = 0
var eligible_character_runtime_ids: Array[int] = []
var delivered_character_runtime_ids: Array[int] = []
var status: StringName = &"open"
var created_sim_tick: int = 0
var delivered_sim_tick: int = -1
var revision: int = 1
var last_result_code: StringName = &""


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or organization_runtime_id <= 0 or task_runtime_id <= 0 or role_id.is_empty():
		errors.append("%s任务席位身份、宗门、任务或职责非法。" % context)
	if not ALLOWED_PUBLICATION_MODES.has(publication_mode):
		errors.append("%s任务席位发布方式非法。" % context)
	if eligible_character_runtime_ids.is_empty():
		errors.append("%s任务席位必须保存合法候选。" % context)
	if publication_mode == &"assigned" and (assigned_character_runtime_id <= 0 or not eligible_character_runtime_ids.has(assigned_character_runtime_id)):
		errors.append("%s指派席位必须引用候选中的真实指派人物。" % context)
	if publication_mode == &"open_recruitment" and assigned_character_runtime_id != 0:
		errors.append("%s公开征集席位发布时不得预设执行者。" % context)
	for character_runtime_id: int in delivered_character_runtime_ids:
		if not eligible_character_runtime_ids.has(character_runtime_id):
			errors.append("%s任务席位向非法候选%d送达。" % [context, character_runtime_id])
	if not ALLOWED_STATUSES.has(status) or created_sim_tick < 0 or revision <= 0:
		errors.append("%s任务席位状态、创建时间或修订号非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	var eligible_ids := eligible_character_runtime_ids.duplicate()
	eligible_ids.sort()
	var delivered_ids := delivered_character_runtime_ids.duplicate()
	delivered_ids.sort()
	return {
		"assigned_character_runtime_id": assigned_character_runtime_id,
		"created_sim_tick": created_sim_tick,
		"delivered_character_runtime_ids": delivered_ids,
		"delivered_sim_tick": delivered_sim_tick,
		"eligible_character_runtime_ids": eligible_ids,
		"last_result_code": String(last_result_code),
		"organization_runtime_id": organization_runtime_id,
		"publication_mode": String(publication_mode),
		"revision": revision,
		"role_id": String(role_id),
		"runtime_id": runtime_id,
		"status": String(status),
		"task_runtime_id": task_runtime_id,
	}
