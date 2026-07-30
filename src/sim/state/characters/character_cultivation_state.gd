class_name CharacterCultivationState
extends RefCounted

var progress_to_next_realm: int = 0
var total_training_sim_ticks: int = 0
var substage_index: int = 1
var immortal_rice_units: int = 0
var immortal_qi_units: int = 0
var remaining_lifespan_sim_ticks: int = 0
var external_lifespan_extension_sim_ticks: int = 0
var mastered_chapter_ids: Array[StringName] = []
var state_version: int = 0


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if progress_to_next_realm < 0 or progress_to_next_realm > 10000 or total_training_sim_ticks < 0 or state_version < 0:
		errors.append("%s修炼进度、累计时长或版本非法。" % context)
	if substage_index < 1 or substage_index > 3 or immortal_rice_units < 0 or immortal_qi_units < 0:
		errors.append("%s小阶段或个人仙稻/仙炁非法。" % context)
	if remaining_lifespan_sim_ticks < 0 or external_lifespan_extension_sim_ticks < 0:
		errors.append("%s寿元状态不得为负。" % context)
	var seen: Dictionary = {}
	for chapter_id: StringName in mastered_chapter_ids:
		if chapter_id.is_empty() or seen.has(chapter_id):
			errors.append("%s功法卷章为空或重复。" % context)
		seen[chapter_id] = true
	return errors


func to_canonical_dict() -> Dictionary:
	var chapters: Array[String] = []
	for chapter_id: StringName in mastered_chapter_ids:
		chapters.append(String(chapter_id))
	chapters.sort()
	return {
		"external_lifespan_extension_sim_ticks": external_lifespan_extension_sim_ticks,
		"immortal_qi_units": immortal_qi_units,
		"immortal_rice_units": immortal_rice_units,
		"mastered_chapter_ids": chapters,
		"progress_to_next_realm": progress_to_next_realm,
		"remaining_lifespan_sim_ticks": remaining_lifespan_sim_ticks,
		"state_version": state_version,
		"substage_index": substage_index,
		"total_training_sim_ticks": total_training_sim_ticks,
	}
