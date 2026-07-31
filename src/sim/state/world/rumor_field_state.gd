class_name RumorFieldState
extends RefCounted

# 地点级事件传播场：记录近期发生的事件摘要，供同地点人物打探/听闻
const DEFAULT_TTL_SIM_TICKS: int = 30 * 1440 * 2  # 2 个标准月

var location_runtime_id: int = 0
var rumors: Array[Dictionary] = []  # [{event_type, actor_id, target_id, item_id, sim_tick, importance, summary}]


func _init(location_id: int) -> void:
	location_runtime_id = location_id


func add_rumor(event_type: StringName, actor_id: int, target_id: int, item_id: int, sim_tick: int, importance: StringName, summary: String) -> void:
	# 同一事件类型 + 同一 actor + 同 Tick 去重，避免重复记录
	for existing: Dictionary in rumors:
		if StringName(existing["event_type"]) == event_type and int(existing["actor_id"]) == actor_id and int(existing["sim_tick"]) == sim_tick:
			return
	rumors.append({
		"event_type": String(event_type),
		"actor_id": actor_id,
		"target_id": target_id,
		"item_id": item_id,
		"sim_tick": sim_tick,
		"importance": String(importance),
		"summary": summary,
	})


func expire_before(sim_tick: int) -> void:
	var expired: Array[Dictionary] = []
	for rumor: Dictionary in rumors:
		if int(rumor["sim_tick"]) < sim_tick - DEFAULT_TTL_SIM_TICKS:
			expired.append(rumor)
	for rumor: Dictionary in expired:
		rumors.erase(rumor)


func get_recent_rumors(max_count: int = 5) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var sorted := rumors.duplicate(true)
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["sim_tick"]) > int(b["sim_tick"])
	)
	for rumor: Dictionary in sorted:
		if result.size() >= max_count:
			break
		result.append(rumor.duplicate(true))
	return result


func to_canonical_dict() -> Dictionary:
	var sorted := rumors.duplicate(true)
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["sim_tick"]) < int(b["sim_tick"])
	)
	return {"location_runtime_id": location_runtime_id, "rumors": sorted}
