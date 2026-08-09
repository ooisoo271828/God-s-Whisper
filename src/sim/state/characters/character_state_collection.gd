class_name CharacterStateCollection
extends RefCounted

var _by_runtime_id: Dictionary = {}
var _runtime_id_by_definition_id: Dictionary = {}
var _runtime_ids_by_location: Dictionary = {}
var _runtime_ids_by_organization: Dictionary = {}


func add(character: Variant) -> bool:
	if character == null or character.runtime_id <= 0 or character.definition_id.is_empty():
		return false
	if character.decision_state == null:
		return false
	if character.location_runtime_id <= 0 or character.cell_runtime_id <= 0:
		return false
	if _by_runtime_id.has(character.runtime_id) or _runtime_id_by_definition_id.has(character.definition_id):
		return false
	_by_runtime_id[character.runtime_id] = character
	_runtime_id_by_definition_id[character.definition_id] = character.runtime_id
	_append_index(_runtime_ids_by_location, character.location_runtime_id, character.runtime_id)
	if character.organization_runtime_id > 0:
		_append_index(_runtime_ids_by_organization, character.organization_runtime_id, character.runtime_id)
	return true


func get_character(runtime_id: int) -> Variant:
	return _by_runtime_id.get(runtime_id)


func get_character_by_definition_id(definition_id: StringName) -> Variant:
	return get_character(int(_runtime_id_by_definition_id.get(definition_id, 0)))


func get_count() -> int:
	return _by_runtime_id.size()


func get_runtime_ids() -> Array[int]:
	var result: Array[int] = []
	for raw_id: Variant in _by_runtime_id.keys():
		result.append(int(raw_id))
	result.sort()
	return result


func has_character(runtime_id: int) -> bool:
	return _by_runtime_id.has(runtime_id)


func get_runtime_ids_at_location(location_runtime_id: int) -> Array[int]:
	return _copy_sorted_index(_runtime_ids_by_location, location_runtime_id)


func get_runtime_ids_in_organization(organization_runtime_id: int) -> Array[int]:
	return _copy_sorted_index(_runtime_ids_by_organization, organization_runtime_id)


# #94：宗门归属变更的唯一权威入口（覆灭散伙 / 立宗入伙），负责维护宗门索引一致性。
func set_organization(runtime_id: int, new_organization_runtime_id: int) -> bool:
	var character: Variant = get_character(runtime_id)
	if character == null or new_organization_runtime_id < 0:
		return false
	if character.organization_runtime_id == new_organization_runtime_id:
		return true
	if character.organization_runtime_id > 0:
		_remove_index(_runtime_ids_by_organization, character.organization_runtime_id, runtime_id)
	character.organization_runtime_id = new_organization_runtime_id
	if new_organization_runtime_id > 0:
		_append_index(_runtime_ids_by_organization, new_organization_runtime_id, runtime_id)
	return true


func move_character(runtime_id: int, new_location_runtime_id: int, new_cell_runtime_id: int) -> bool:
	var character: Variant = get_character(runtime_id)
	if character == null or new_location_runtime_id <= 0 or new_cell_runtime_id <= 0:
		return false
	if character.location_runtime_id == new_location_runtime_id and character.cell_runtime_id == new_cell_runtime_id:
		return true
	_remove_index(_runtime_ids_by_location, character.location_runtime_id, runtime_id)
	character.location_runtime_id = new_location_runtime_id
	character.cell_runtime_id = new_cell_runtime_id
	_append_index(_runtime_ids_by_location, new_location_runtime_id, runtime_id)
	return true


func validate_references(map_state: Variant, organizations: Variant, items: Variant = null) -> Array[String]:
	var errors: Array[String] = []
	for character: Variant in _by_runtime_id.values():
		var location: Variant = map_state.get_location(character.location_runtime_id)
		if location == null:
			errors.append("人物%d引用了不存在的地点%d。" % [character.runtime_id, character.location_runtime_id])
		elif location.cell_runtime_id != character.cell_runtime_id:
			errors.append("人物%d的格子与地点所属格子不一致。" % character.runtime_id)
		if not map_state.has_cell(character.cell_runtime_id):
			errors.append("人物%d引用了不存在的格子%d。" % [character.runtime_id, character.cell_runtime_id])
		if character.organization_runtime_id > 0 and not organizations.has_organization(character.organization_runtime_id):
			errors.append("人物%d引用了不存在的宗门%d。" % [character.runtime_id, character.organization_runtime_id])
		if character.life_state not in [&"alive", &"dead"]:
			errors.append("人物%d生命枚举非法。" % character.runtime_id)
		elif character.life_state == &"alive" and (character.died_sim_tick >= 0 or character.estate_settled or not character.death_cause_code.is_empty()):
			errors.append("存活人物%d包含死亡结算状态。" % character.runtime_id)
		elif character.life_state == &"dead" and (character.died_sim_tick < 0 or not character.estate_settled or character.death_cause_code.is_empty() or character.vital_state.health != 0):
			errors.append("死亡人物%d尚未完整结算。" % character.runtime_id)
		errors.append_array(character.decision_state.validate("人物%d" % character.runtime_id))
		errors.append_array(character.vital_state.validate("人物%d生命状态" % character.runtime_id))
		errors.append_array(character.cultivation_state.validate("人物%d修炼状态" % character.runtime_id))
		if character.cultivation_state.assigned_inheritance_item_runtime_id > 0 and items != null:
			var inheritance_item: Variant = items.get_item(character.cultivation_state.assigned_inheritance_item_runtime_id)
			if inheritance_item == null or not inheritance_item.content_chapter_ids.has(character.cultivation_state.assigned_inheritance_chapter_id):
				errors.append("人物%d分配的传承实体书或卷章不存在。" % character.runtime_id)
			elif character.organization_runtime_id <= 0 or inheritance_item.claimant_kind != &"organization" or inheritance_item.claimant_runtime_id != character.organization_runtime_id:
				errors.append("人物%d分配的传承书不属于其宗门。" % character.runtime_id)
		errors.append_array(character.livelihood_state.validate("人物%d生计状态" % character.runtime_id))
		var cognition: Variant = character.decision_state.cognition
		for known_character_id: int in cognition.known_character_runtime_ids:
			if not has_character(known_character_id):
				errors.append("人物%d认知引用了不存在的人物%d。" % [character.runtime_id, known_character_id])
		for known_cell_id: int in cognition.known_cell_runtime_ids:
			if not map_state.has_cell(known_cell_id):
				errors.append("人物%d认知引用了不存在的格子%d。" % [character.runtime_id, known_cell_id])
		for known_location_id: int in cognition.known_location_runtime_ids:
			if not map_state.has_location(known_location_id):
				errors.append("人物%d认知引用了不存在的地点%d。" % [character.runtime_id, known_location_id])
		for known_route_id: int in cognition.known_route_runtime_ids:
			if map_state.get_route(known_route_id) == null:
				errors.append("人物%d认知引用了不存在的路线%d。" % [character.runtime_id, known_route_id])
		for known_organization_id: int in cognition.known_organization_runtime_ids:
			if not organizations.has_organization(known_organization_id):
				errors.append("人物%d认知引用了不存在的宗门%d。" % [character.runtime_id, known_organization_id])
		for task_commitment: Variant in character.decision_state.organization_task_commitments:
			var task: Variant = organizations.get_task(task_commitment.organization_task_runtime_id)
			var slot: Variant = organizations.get_task_slot(task_commitment.participant_slot_runtime_id)
			if task == null:
				errors.append("人物%d任务承诺%d引用了不存在的宗门任务。" % [character.runtime_id, task_commitment.runtime_id])
			if slot == null or slot.task_runtime_id != task_commitment.organization_task_runtime_id:
				errors.append("人物%d任务承诺%d引用了不匹配的参与席位。" % [character.runtime_id, task_commitment.runtime_id])
			if task_commitment.character_runtime_id != character.runtime_id:
				errors.append("人物%d任务承诺%d的人物归属不一致。" % [character.runtime_id, task_commitment.runtime_id])
		for job: Variant in character.decision_state.jobs:
			if job.source_organization_task_runtime_id <= 0:
				continue
			if organizations.get_task(job.source_organization_task_runtime_id) == null:
				errors.append("人物%d Job%d引用了不存在的宗门任务。" % [character.runtime_id, job.runtime_id])
			var matching_commitment_found := false
			for task_commitment: Variant in character.decision_state.organization_task_commitments:
				if task_commitment.runtime_id == job.source_task_commitment_runtime_id:
					matching_commitment_found = true
					break
			if not matching_commitment_found:
				errors.append("人物%d Job%d引用了不存在的任务承诺。" % [character.runtime_id, job.runtime_id])
	return errors


func to_canonical_array() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for runtime_id: int in get_runtime_ids():
		result.append(get_character(runtime_id).to_canonical_dict())
	return result


func _append_index(index: Dictionary, key: int, runtime_id: int) -> void:
	if not index.has(key):
		var new_values: Array[int] = []
		index[key] = new_values
	var values: Array[int] = index[key]
	values.append(runtime_id)


func _copy_sorted_index(index: Dictionary, key: int) -> Array[int]:
	if not index.has(key):
		return []
	var result: Array[int] = index[key].duplicate()
	result.sort()
	return result


func _remove_index(index: Dictionary, key: int, runtime_id: int) -> void:
	if not index.has(key):
		return
	var values: Array[int] = index[key]
	values.erase(runtime_id)
	if values.is_empty():
		index.erase(key)
