class_name CharacterLivelihoodState
extends RefCounted

var basic_resource_units: int = 3
var target_resource_units: int = 3
var total_resource_units_gathered: int = 0
var social_interaction_count: int = 0
var information_action_count: int = 0
var routine_action_count: int = 0
var fallback_action_count: int = 0
var last_result_code: StringName = &""
var version: int = 1


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	for value: int in [basic_resource_units, target_resource_units, total_resource_units_gathered,
		social_interaction_count, information_action_count, routine_action_count, fallback_action_count]:
		if value < 0:
			errors.append("%s生计资源和行为累计不得为负。" % context)
			break
	if target_resource_units <= 0 or version <= 0:
		errors.append("%s生计目标和版本必须为正整数。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"basic_resource_units": basic_resource_units,
		"fallback_action_count": fallback_action_count,
		"information_action_count": information_action_count,
		"last_result_code": String(last_result_code),
		"routine_action_count": routine_action_count,
		"social_interaction_count": social_interaction_count,
		"target_resource_units": target_resource_units,
		"total_resource_units_gathered": total_resource_units_gathered,
		"version": version,
	}
