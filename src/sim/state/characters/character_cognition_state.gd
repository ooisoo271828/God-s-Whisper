class_name CharacterCognitionState
extends RefCounted

var version: int = 1
var known_character_runtime_ids: Array[int] = []
var known_cell_runtime_ids: Array[int] = []
var known_location_runtime_ids: Array[int] = []
var known_route_runtime_ids: Array[int] = []
var known_organization_runtime_ids: Array[int] = []
var recent_rumors: Array[Dictionary] = []  # [{event_type, actor_id, target_id, item_id, sim_tick, importance, summary}]

const MAX_RUMORS: int = 8


func add_known_character(runtime_id: int) -> void:
	_add_unique(known_character_runtime_ids, runtime_id)


func add_known_cell(runtime_id: int) -> void:
	_add_unique(known_cell_runtime_ids, runtime_id)


func add_known_location(runtime_id: int) -> void:
	_add_unique(known_location_runtime_ids, runtime_id)


func add_known_route(runtime_id: int) -> void:
	_add_unique(known_route_runtime_ids, runtime_id)


func add_known_organization(runtime_id: int) -> void:
	_add_unique(known_organization_runtime_ids, runtime_id)


func hear_rumor(rumor: Dictionary) -> void:
	if rumor.is_empty() or not rumor.has("event_type") or not rumor.has("sim_tick"):
		return
	# 去重：同一事件类型 + 同一 actor + 同一 tick
	for existing: Dictionary in recent_rumors:
		if String(existing.get("event_type", "")) == String(rumor["event_type"]) and int(existing.get("actor_id", 0)) == int(rumor.get("actor_id", 0)) and int(existing.get("sim_tick", 0)) == int(rumor["sim_tick"]):
			return
	recent_rumors.append(rumor.duplicate(true))
	if recent_rumors.size() > MAX_RUMORS:
		recent_rumors.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return int(a.get("sim_tick", 0)) > int(b.get("sim_tick", 0))
		)
		recent_rumors.resize(MAX_RUMORS)


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if version <= 0:
		errors.append("%s认知版本必须为正整数。" % context)
	for values: Array[int] in [
		known_character_runtime_ids, known_cell_runtime_ids, known_location_runtime_ids,
		known_route_runtime_ids, known_organization_runtime_ids,
	]:
		var seen: Dictionary = {}
		for runtime_id: int in values:
			if runtime_id <= 0 or seen.has(runtime_id):
				errors.append("%s认知集合包含非法或重复运行ID。" % context)
				break
			seen[runtime_id] = true
	return errors


func to_canonical_dict() -> Dictionary:
	var sorted_rumors := recent_rumors.duplicate(true)
	sorted_rumors.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("sim_tick", 0)) < int(b.get("sim_tick", 0))
	)
	return {
		"known_cell_runtime_ids": _sorted_copy(known_cell_runtime_ids),
		"known_character_runtime_ids": _sorted_copy(known_character_runtime_ids),
		"known_location_runtime_ids": _sorted_copy(known_location_runtime_ids),
		"known_organization_runtime_ids": _sorted_copy(known_organization_runtime_ids),
		"known_route_runtime_ids": _sorted_copy(known_route_runtime_ids),
		"recent_rumors": sorted_rumors,
		"version": version,
	}


func _add_unique(values: Array[int], runtime_id: int) -> void:
	if runtime_id > 0 and not values.has(runtime_id):
		values.append(runtime_id)


func _sorted_copy(values: Array[int]) -> Array[int]:
	var result: Array[int] = values.duplicate()
	result.sort()
	return result
