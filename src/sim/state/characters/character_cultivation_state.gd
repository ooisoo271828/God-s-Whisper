class_name CharacterCultivationState
extends RefCounted

var progress_to_next_realm: int = 0
var total_training_sim_ticks: int = 0
var substage_index: int = 1
var immortal_rice_units: int = 0
var immortal_qi_units: int = 0
var token_units: int = 0  # 批次4 / 4A：宗门点券余额（任务发行、商店回笼销毁）
var remaining_lifespan_sim_ticks: int = 0
var external_lifespan_extension_sim_ticks: int = 0
var mastered_chapter_ids: Array[StringName] = []
var last_lifespan_settled_sim_tick: int = 0
var lifespan_pill_extension_sim_ticks: int = 0
var last_pill_consumed_sim_tick: int = -1
# S7 功法传播门槛：上次抄书（著作）的 sim_tick，用于抄书 CD（按书境界 2-12 月）。
var last_technique_write_sim_tick: int = -1
var breakthrough_attempt_count: int = 0
var last_breakthrough_result_code: StringName = &""
var progression_history: Array[Dictionary] = []
var assigned_inheritance_item_runtime_id: int = 0
var assigned_inheritance_chapter_id: StringName = &""
var inheritance_assigned_sim_tick: int = -1
var state_version: int = 0


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if progress_to_next_realm < 0 or progress_to_next_realm > 10000 or total_training_sim_ticks < 0 or state_version < 0:
		errors.append("%s修炼进度、累计时长或版本非法。" % context)
	if substage_index < 1 or substage_index > 3 or immortal_rice_units < 0 or immortal_qi_units < 0 or token_units < 0:
		errors.append("%s小阶段或个人仙稻/仙炁/点券非法。" % context)
	if remaining_lifespan_sim_ticks < 0 or external_lifespan_extension_sim_ticks < 0:
		errors.append("%s寿元状态不得为负。" % context)
	if last_technique_write_sim_tick < -1:
		errors.append("%s上次抄书时刻非法。" % context)
	if lifespan_pill_extension_sim_ticks < 0 or last_pill_consumed_sim_tick < -1:
		errors.append("%s寿元丹累计加寿或上次服用时刻非法。" % context)
	if last_lifespan_settled_sim_tick < 0 or breakthrough_attempt_count < 0:
		errors.append("%s寿元结算水位或突破次数非法。" % context)
	if assigned_inheritance_item_runtime_id < 0 or inheritance_assigned_sim_tick < -1:
		errors.append("%s传承分配引用或时刻非法。" % context)
	if (assigned_inheritance_item_runtime_id > 0) != (not assigned_inheritance_chapter_id.is_empty() and inheritance_assigned_sim_tick >= 0):
		errors.append("%s传承物品、卷章与时刻必须同时存在。" % context)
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
		"assigned_inheritance_chapter_id": String(assigned_inheritance_chapter_id),
		"assigned_inheritance_item_runtime_id": assigned_inheritance_item_runtime_id,
		"external_lifespan_extension_sim_ticks": external_lifespan_extension_sim_ticks,
		"immortal_qi_units": immortal_qi_units,
		"immortal_rice_units": immortal_rice_units,
		"inheritance_assigned_sim_tick": inheritance_assigned_sim_tick,
		"last_breakthrough_result_code": String(last_breakthrough_result_code),
		"last_lifespan_settled_sim_tick": last_lifespan_settled_sim_tick,
		"last_pill_consumed_sim_tick": last_pill_consumed_sim_tick,
		"lifespan_pill_extension_sim_ticks": lifespan_pill_extension_sim_ticks,
		"mastered_chapter_ids": chapters,
		"progress_to_next_realm": progress_to_next_realm,
		"remaining_lifespan_sim_ticks": remaining_lifespan_sim_ticks,
		"breakthrough_attempt_count": breakthrough_attempt_count,
		"progression_history": progression_history.duplicate(true),
		"state_version": state_version,
		"substage_index": substage_index,
		"token_units": token_units,
		"total_training_sim_ticks": total_training_sim_ticks,
	}
