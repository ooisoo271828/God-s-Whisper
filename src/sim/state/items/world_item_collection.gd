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


func drop_owned_items(character_runtime_id: int, location_runtime_id: int) -> Array[int]:
	var result: Array[int] = []
	for item: Variant in get_items_owned_by(character_runtime_id):
		item.owner_character_runtime_id = 0
		item.location_runtime_id = location_runtime_id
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
	return errors


func to_canonical_array() -> Array[Dictionary]:
	var ids: Array[int] = []
	for raw_id: Variant in _by_runtime_id.keys(): ids.append(int(raw_id))
	ids.sort()
	var result: Array[Dictionary] = []
	for runtime_id: int in ids: result.append(get_item(runtime_id).to_canonical_dict())
	return result
