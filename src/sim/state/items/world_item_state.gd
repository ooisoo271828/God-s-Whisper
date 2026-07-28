class_name WorldItemState
extends RefCounted

var runtime_id: int = 0
var definition_id: StringName = &""
var quantity: int = 1
var owner_character_runtime_id: int = 0
var location_runtime_id: int = 0
var source_challenge_definition_id: StringName = &""
var created_sim_tick: int = 0


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or definition_id.is_empty() or quantity <= 0 or created_sim_tick < 0:
		errors.append("%s物品身份、数量或时刻非法。" % context)
	if (owner_character_runtime_id > 0) == (location_runtime_id > 0):
		errors.append("%s物品必须且只能归人物或地点之一所有。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"created_sim_tick": created_sim_tick,
		"definition_id": String(definition_id),
		"location_runtime_id": location_runtime_id,
		"owner_character_runtime_id": owner_character_runtime_id,
		"quantity": quantity,
		"runtime_id": runtime_id,
		"source_challenge_definition_id": String(source_challenge_definition_id),
	}
