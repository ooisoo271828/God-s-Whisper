class_name WorldItemCollection
extends RefCounted

const ITEM_STATE_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")

var _by_runtime_id: Dictionary = {}


func add(item: Variant) -> bool:
	if item == null or item.runtime_id <= 0 or _by_runtime_id.has(item.runtime_id):
		return false
	_by_runtime_id[item.runtime_id] = item
	return true


func get_item(runtime_id: int) -> Variant:
	return _by_runtime_id.get(runtime_id)


func has_item(runtime_id: int) -> bool:
	return _by_runtime_id.has(runtime_id)


func get_items_owned_by(character_runtime_id: int) -> Array:
	var result: Array = []
	for item: Variant in _by_runtime_id.values():
		if item.owner_character_runtime_id == character_runtime_id:
			result.append(item)
	result.sort_custom(func(left: Variant, right: Variant) -> bool: return left.runtime_id < right.runtime_id)
	return result


func get_items_at_location(location_runtime_id: int) -> Array:
	var result: Array = []
	for item: Variant in _by_runtime_id.values():
		if item.location_runtime_id == location_runtime_id:
			result.append(item)
	result.sort_custom(func(left: Variant, right: Variant) -> bool: return left.runtime_id < right.runtime_id)
	return result


func get_items_in_container(container_item_runtime_id: int) -> Array:
	var result: Array = []
	for item: Variant in _by_runtime_id.values():
		if item.container_item_runtime_id == container_item_runtime_id:
			result.append(item)
	result.sort_custom(func(left: Variant, right: Variant) -> bool: return left.runtime_id < right.runtime_id)
	return result


func remove(runtime_id: int) -> bool:
	if not _by_runtime_id.has(runtime_id):
		return false
	_by_runtime_id.erase(runtime_id)
	return true


func drop_owned_items(character_runtime_id: int, location_runtime_id: int) -> Array[int]:
	var result: Array[int] = []
	for item: Variant in get_items_owned_by(character_runtime_id):
		item.reserved_job_runtime_id = 0
		item.reserved_trade_runtime_id = 0
		item.owner_character_runtime_id = 0
		item.location_runtime_id = location_runtime_id
		item.claimant_kind = &"unowned"
		item.claimant_runtime_id = 0
		result.append(item.runtime_id)
	return result


func validate(world_state: WorldState) -> Array[String]:
	var errors: Array[String] = []
	for item: Variant in _by_runtime_id.values():
		errors.append_array(item.validate("物品%d" % item.runtime_id))
		if item.owner_character_runtime_id > 0 and not world_state.characters.has_character(item.owner_character_runtime_id):
			errors.append("物品%d引用未知人物。" % item.runtime_id)
		if item.location_runtime_id > 0 and not world_state.map_state.has_location(item.location_runtime_id):
			errors.append("物品%d引用未知地点。" % item.runtime_id)
		if item.container_item_runtime_id > 0:
			var container: Variant = get_item(item.container_item_runtime_id)
			if container == null or container.container_capacity <= 0:
				errors.append("物品%d引用未知或非容器物品。" % item.runtime_id)
			elif container.container_item_runtime_id > 0:
				errors.append("物品%d形成了禁止的嵌套容器。" % item.runtime_id)
		if item.claimant_kind == &"character" and not world_state.characters.has_character(item.claimant_runtime_id):
			errors.append("物品%d权益引用未知人物。" % item.runtime_id)
		if item.claimant_kind == &"organization" and world_state.organizations.get_organization(item.claimant_runtime_id) == null:
			errors.append("物品%d权益引用未知宗门。" % item.runtime_id)
		if item.reserved_job_runtime_id > 0:
			var matching_job_found := false
			for character: Variant in world_state.characters.to_canonical_array():
				for job: Dictionary in character["decision_state"]["jobs"]:
					if int(job["runtime_id"]) == item.reserved_job_runtime_id and int(job.get("target_item_runtime_id", 0)) == item.runtime_id and StringName(job["status"]) in [&"scheduled", &"running"]:
						matching_job_found = true
						break
				if matching_job_found:
					break
			if not matching_job_found:
				errors.append("物品%d引用了不存在或非活动的占用 Job%d。" % [item.runtime_id, item.reserved_job_runtime_id])
	return errors


func to_canonical_array() -> Array[Dictionary]:
	var ids: Array[int] = []
	for raw_id: Variant in _by_runtime_id.keys(): ids.append(int(raw_id))
	ids.sort()
	var result: Array[Dictionary] = []
	for runtime_id: int in ids: result.append(get_item(runtime_id).to_canonical_dict())
	return result
