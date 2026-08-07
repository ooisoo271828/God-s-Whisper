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


# 复合全序键比较器（升序）：sim_tick → actor_id → target_id → item_id → event_type → summary
# sort_custom 非稳定排序；仅按 sim_tick 排序时同 tick 传闻顺序不确定，
# 导致存读档 canonical 哈希不匹配。加复合 tie-breaker 使对任意输入顺序确定性输出。
static func _rumor_less(a: Dictionary, b: Dictionary) -> bool:
	var a_tick: int = int(a["sim_tick"])
	var b_tick: int = int(b["sim_tick"])
	if a_tick != b_tick:
		return a_tick < b_tick
	var a_actor: int = int(a["actor_id"])
	var b_actor: int = int(b["actor_id"])
	if a_actor != b_actor:
		return a_actor < b_actor
	var a_target: int = int(a["target_id"])
	var b_target: int = int(b["target_id"])
	if a_target != b_target:
		return a_target < b_target
	var a_item: int = int(a["item_id"])
	var b_item: int = int(b["item_id"])
	if a_item != b_item:
		return a_item < b_item
	var a_type: String = String(a["event_type"])
	var b_type: String = String(b["event_type"])
	if a_type != b_type:
		return a_type < b_type
	return String(a["summary"]) < String(b["summary"])


func get_recent_rumors(max_count: int = 5) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var sorted := rumors.duplicate(true)
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _rumor_less(b, a)
	)
	for rumor: Dictionary in sorted:
		if result.size() >= max_count:
			break
		result.append(rumor.duplicate(true))
	return result


func to_canonical_dict() -> Dictionary:
	var sorted := rumors.duplicate(true)
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _rumor_less(a, b)
	)
	return {"location_runtime_id": location_runtime_id, "rumors": sorted}
