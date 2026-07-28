class_name CharacterCultivationState
extends RefCounted

var progress_to_next_realm: int = 0
var total_training_sim_ticks: int = 0
var state_version: int = 0


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if progress_to_next_realm < 0 or progress_to_next_realm > 10000 or total_training_sim_ticks < 0 or state_version < 0:
		errors.append("%s修炼进度、累计时长或版本非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"progress_to_next_realm": progress_to_next_realm,
		"state_version": state_version,
		"total_training_sim_ticks": total_training_sim_ticks,
	}
