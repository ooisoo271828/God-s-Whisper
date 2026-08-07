class_name PerceptionService
extends RefCounted

# 批次5 / 5F：认知行为服务——调查痕迹、扫描气息，按观察者知识将信号解释为 InfoItem。
# 原则：无知识者只得到低精度结果；调查不伪造信息（低知识 -> 模糊主张，不编造具体技能/身份）。

const MINUTES_PER_STANDARD_DAY: int = 1440

var _category_by_item: Dictionary = {}  # item_definition_id -> item_category


func _init(catalog: ConfigCatalog = null) -> void:
	if catalog == null:
		return
	for row: Dictionary in catalog.get_csv_rows(&"item_definitions"):
		_category_by_item[StringName(row["item_id"])] = StringName(String(row.get("item_category", "")))


func investigate_trace(world_state: WorldState, character: Variant, trace_id: int) -> Dictionary:
	if world_state == null or world_state.traces == null:
		return _rejected("world_invalid")
	if character == null or character.life_state != &"alive":
		return _rejected("observer_invalid")
	var trace: Variant = world_state.traces.get_trace(trace_id)
	if trace == null:
		return _rejected("trace_missing")
	if character.location_runtime_id != int(trace.location_runtime_id):
		return _rejected("observer_not_at_trace")
	var precision := _explain_signal(character, trace)
	# 调查结果进入认知（5G：InfoItem 可被决策消费）；精度按知识解释，不改变客观事实
	var item: Variant = null
	if character.decision_state != null and character.decision_state.cognition != null:
		item = character.decision_state.cognition.add_info_item(
			character.runtime_id, &"trace", int(trace.runtime_id), int(trace.carrier_runtime_id),
			StringName("trace_%s" % String(trace.trace_kind)), &"medium", precision,
			String(trace.summary), &"investigate_trace", world_state.absolute_sim_tick, world_state.allocate_runtime_id())
	return {
		"accepted": item != null,
		"errors": [] as Array[String],
		"event_specs": [{
			"actor_ids": [character.runtime_id],
			"event_type": "trace_investigated",
			"payload": {"character_runtime_id": character.runtime_id, "precision": String(precision), "trace_runtime_id": trace_id},
			"priority": 45,
			"result_code": "trace_investigation_completed",
			"target_ids": [trace_id],
		}],
		"precision": String(precision),
	}


# MVP 扫描：检测同地目标角色的重要物品气息（重要品类可能泄露气息）。
func scan_storage(world_state: WorldState, character: Variant, target_character_runtime_id: int) -> Dictionary:
	if world_state == null or character == null or character.life_state != &"alive":
		return _rejected("observer_invalid")
	var target: Variant = world_state.characters.get_character(target_character_runtime_id)
	if target == null or target.life_state != &"alive" or target.location_runtime_id != character.location_runtime_id:
		return _rejected("target_not_colocated")
	var detected_item_id := 0
	var detected_category := &""
	for item: Variant in world_state.items.get_items_owned_by(target_character_runtime_id):
		var cat := _item_category(item)
		if cat == &"important_manual" or cat == &"challenge_loot":
			detected_item_id = int(item.runtime_id)
			detected_category = cat
			break
	if detected_item_id <= 0:
		return {"accepted": true, "detected": false, "errors": [] as Array[String], "event_specs": [] as Array[Dictionary]}
	var precision := &"detected"
	if character.knowledge_state != null and character.knowledge_state.get_knowledge_level(&"item", StringName(_item_definition_id(world_state, detected_item_id))) >= 3:
		precision = &"identified"
	if character.decision_state != null and character.decision_state.cognition != null:
		character.decision_state.cognition.add_info_item(
			character.runtime_id, &"scent", target_character_runtime_id, detected_item_id,
			&"item_scent", &"medium", precision, "目标携带重要物品气息", &"scan_storage",
			world_state.absolute_sim_tick, world_state.allocate_runtime_id())
	return {
		"accepted": true,
		"detected": true,
		"errors": [] as Array[String],
		"event_specs": [{
			"actor_ids": [character.runtime_id],
			"event_type": "item_scent_detected",
			"payload": {"character_runtime_id": character.runtime_id, "item_runtime_id": detected_item_id, "precision": String(precision), "target_character_runtime_id": target_character_runtime_id},
			"priority": 45,
			"result_code": "storage_scan_completed",
			"target_ids": [target_character_runtime_id],
		}],
	}


# 按观察者知识解释信号：无知识 -> vague；相关道途/技能知识识得（>=2）-> detected；熟知及以上（>=3）-> identified。
func _explain_signal(character: Variant, trace: Variant) -> StringName:
	var level := 0
	if character.knowledge_state != null:
		level = maxi(level, character.knowledge_state.get_knowledge_level(&"trace", StringName(trace.signature)))
		level = maxi(level, character.knowledge_state.get_knowledge_level(&"technique", StringName(trace.signature)))
	if level >= 3:
		return &"identified"
	if level >= 2:
		return &"detected"
	return &"vague"


func _item_category(item: Variant) -> StringName:
	return StringName(_category_by_item.get(item.definition_id, &""))


func _item_definition_id(world_state: WorldState, item_runtime_id: int) -> StringName:
	var item: Variant = world_state.items.get_item(item_runtime_id)
	return &"" if item == null else StringName(item.definition_id)


func _rejected(reason: String) -> Dictionary:
	return {"accepted": false, "detected": false, "errors": [] as Array[String], "reason_code": reason}
