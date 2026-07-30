class_name WorldItemState
extends RefCounted

var runtime_id: int = 0
var definition_id: StringName = &""
var quantity: int = 1
var owner_character_runtime_id: int = 0
var location_runtime_id: int = 0
var container_item_runtime_id: int = 0
var claimant_kind: StringName = &"unowned"
var claimant_runtime_id: int = 0
var is_stackable: bool = false
var max_stack: int = 1
var container_capacity: int = 0
var reserved_trade_runtime_id: int = 0
var reserved_job_runtime_id: int = 0
var content_chapter_ids: Array[StringName] = []
var source_challenge_definition_id: StringName = &""
var source_event_id: int = 0
var created_sim_tick: int = 0


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or definition_id.is_empty() or quantity <= 0 or created_sim_tick < 0:
		errors.append("%s物品身份、数量或时刻非法。" % context)
	var custody_count := int(owner_character_runtime_id > 0) + int(location_runtime_id > 0) + int(container_item_runtime_id > 0)
	if custody_count != 1:
		errors.append("%s物品必须且只能由人物、地点或容器之一保管。" % context)
	if claimant_kind not in [&"unowned", &"character", &"organization"]:
		errors.append("%s物品权益归属类型非法。" % context)
	if (claimant_kind == &"unowned") != (claimant_runtime_id == 0):
		errors.append("%s物品权益归属类型与运行ID不匹配。" % context)
	if max_stack <= 0 or quantity > max_stack or (not is_stackable and quantity != 1):
		errors.append("%s物品堆叠数量非法。" % context)
	if container_capacity < 0 or reserved_trade_runtime_id < 0 or reserved_job_runtime_id < 0 or source_event_id < 0:
		errors.append("%s物品容器、交易预留或来源事件非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	var chapters: Array[String] = []
	for chapter_id: StringName in content_chapter_ids:
		chapters.append(String(chapter_id))
	chapters.sort()
	return {
		"claimant_kind": String(claimant_kind),
		"claimant_runtime_id": claimant_runtime_id,
		"container_capacity": container_capacity,
		"container_item_runtime_id": container_item_runtime_id,
		"content_chapter_ids": chapters,
		"created_sim_tick": created_sim_tick,
		"definition_id": String(definition_id),
		"is_stackable": is_stackable,
		"location_runtime_id": location_runtime_id,
		"max_stack": max_stack,
		"owner_character_runtime_id": owner_character_runtime_id,
		"quantity": quantity,
		"reserved_trade_runtime_id": reserved_trade_runtime_id,
		"reserved_job_runtime_id": reserved_job_runtime_id,
		"runtime_id": runtime_id,
		"source_challenge_definition_id": String(source_challenge_definition_id),
		"source_event_id": source_event_id,
	}
