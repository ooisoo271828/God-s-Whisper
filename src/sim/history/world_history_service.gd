class_name WorldHistoryService
extends RefCounted

const DETERMINISTIC_SORT := preload("res://src/sim/ordering/deterministic_sort.gd")

# 从事件库聚合生成人物历史足迹（五类），只读服务不改变权威状态

const FOOTPRINT_EVENTS: Dictionary = {
	&"传承": [&"technique_inheritance_assigned", &"organization_task_item_picked_up"],
	&"知识": [&"cultivation_progression_resolved", &"realm_breakthrough", &"substage_breakthrough"],
	&"组织": [&"organization_position_appointed", &"organization_decision_activated", &"territory_claimed"],
	&"资源": [&"item_transferred", &"trade_completed", &"territory_production_settled"],
	&"事件": [&"combat_resolved", &"character_died", &"newcomer_entered_world", &"wilderness_challenge_resolved"],
}


func build_character_footprints(world_state: WorldState, character_runtime_id: int, max_entries: int = 12) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if world_state == null or world_state.event_store == null:
		return result
	var events: Array = world_state.event_store.to_canonical_array()
	var collected: Array[Dictionary] = []
	for raw: Dictionary in events:
		var event_type := StringName(raw.get("event_type", ""))
		var actor_ids: Array = raw.get("actor_ids", [])
		var involved := false
		for raw_id: Variant in actor_ids:
			if int(raw_id) == character_runtime_id:
				involved = true
				break
		if not involved:
			var payload: Dictionary = raw.get("structured_payload", {})
			if int(payload.get("character_runtime_id", 0)) == character_runtime_id or int(payload.get("actor_runtime_id", 0)) == character_runtime_id:
				involved = true
		if not involved:
			continue
		var category := _category_of(event_type)
		if category.is_empty():
			continue
		collected.append({
			"category": category,
			"event_type": String(event_type),
			"event_id": int(raw.get("event_id", 0)),
			"sim_tick": int(raw.get("world_tick", 0)),
			"result_code": String(raw.get("result_code", "")),
			"summary": _summarize(event_type, raw.get("structured_payload", {})),
		})
	collected.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["sim_tick"]) > int(b["sim_tick"])
	)
	for entry: Dictionary in collected:
		if result.size() >= max_entries:
			break
		result.append(entry)
	return result


func _category_of(event_type: StringName) -> String:
	for category: String in FOOTPRINT_EVENTS.keys():
		var event_list: Array = FOOTPRINT_EVENTS[category]
		for candidate: StringName in event_list:
			if candidate == event_type:
				return category
	return ""


func _summarize(event_type: StringName, payload: Dictionary) -> String:
	var parts: Array[String] = []
	var keys := payload.keys()
	DETERMINISTIC_SORT.mixed_string_keys_in_place(keys)
	for key: Variant in keys:
		var value: Variant = payload[key]
		if value is int or value is String or value is StringName:
			parts.append("%s=%s" % [String(key), str(value)])
		elif value is bool:
			parts.append("%s=%s" % [String(key), "true" if value else "false"])
	return "%s(%s)" % [String(event_type), " ".join(parts).left(60)]
