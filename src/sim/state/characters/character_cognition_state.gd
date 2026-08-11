class_name CharacterCognitionState
extends RefCounted

# 批次5 / 5B-5C：人物认知——InfoItem 集合（替代旧 recent_rumors 扁平字典）。
# 客观事实（事件/物品状态）与人物 InfoItem 分层：不同角色对同一事实可有不同精度/偏差。
# 生命周期：按价值层配置寿命（negligible 3月 ~ extreme 40年）；同合并键（kind+subject+topic）替换/刷新
# （寿命继承：新寿命 = 配置寿命 - 已存活时间，不因合并重置新鲜度）；容量治理与过期清理防无限增长。

const INFO_ITEM_SCRIPT := preload("res://src/sim/state/characters/character_info_item_state.gd")
const MAX_INFO_ITEMS: int = 24
const TIER_BY_IMPORTANCE := {
	&"critical": &"high",
	&"important": &"medium",
	&"general": &"low",
	&"trivial": &"negligible",
}

var version: int = 1
var known_character_runtime_ids: Array[int] = []
var known_cell_runtime_ids: Array[int] = []
var known_location_runtime_ids: Array[int] = []
var known_route_runtime_ids: Array[int] = []
var known_organization_runtime_ids: Array[int] = []
var info_items: Array[RefCounted] = []  # CharacterInfoItemState（5B 权威结构）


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


# 兼容入口：旧传闻字典（world 侧传播场）听入 -> 映射为 InfoItem。
# runtime_id 由世界分配（全局唯一，存读档一致）；调用点（interaction_resolver/job_scheduler）需传入 world_state。
func hear_rumor(world_state: WorldState, owner_character_runtime_id: int, rumor: Dictionary) -> void:
	if rumor.is_empty() or not rumor.has("event_type") or not rumor.has("sim_tick"):
		return
	var importance := StringName(String(rumor.get("importance", "general")))
	var tier: StringName = StringName(TIER_BY_IMPORTANCE.get(importance, &"low"))
	add_info_item(
		owner_character_runtime_id,
		&"rumor",
		int(rumor.get("actor_id", 0)),
		int(rumor.get("item_id", 0)),
		StringName(String(rumor["event_type"])),
		tier,
		&"vague",
		String(rumor.get("summary", "")),
		&"rumor_field",
		int(rumor["sim_tick"]),
		world_state.allocate_runtime_id()
	)


# 5B 权威入口：新增/合并一个 InfoItem（runtime_id 由世界分配）。同合并键已存在 -> 替换并做寿命继承。
func add_info_item(owner_character_runtime_id: int, kind: StringName, subject_runtime_id: int, object_runtime_id: int, topic: StringName, value_tier: StringName, precision: StringName, summary: String, source_code: StringName, sim_tick: int, runtime_id: int) -> Variant:
	var merge_key := "%s:%d:%s" % [String(kind), subject_runtime_id, String(topic)]
	# 存读档等价性铁律：过期 InfoItem 必须在"每次听闻"时及时清理，而不能等到"下次新增"才清理。
	# 原实现仅在新增加分支调用 _enforce_capacity（含 expire_due），merge 分支不清理 → 过期项滞留，
	# 其过期的 acquired_sim_tick 经 merge 的 mini 被粘住；而"下次新增"在两模式发生月份不同 →
	# 清理时机不同 → 同一传闻 acquired_sim_tick 分歧 → 5+5≠10（角色 513 发薪传闻实证）。
	# 故每次听闻先 expire_due，使过期项清理时机确定性。
	expire_due(sim_tick)
	var earliest_acquired := sim_tick
	var existing_item: Variant = null
	for existing: RefCounted in info_items:
		if existing.merge_key == merge_key:
			existing_item = existing
			earliest_acquired = mini(earliest_acquired, int(existing.acquired_sim_tick))
			break
	if existing_item != null:
		# 寿命继承：新寿命 = 新配置寿命 - 已存活时间（已存活 = now - 最早获取）；不因合并重置新鲜度
		var lifetime: int = INFO_ITEM_SCRIPT.lifetime_ticks(value_tier)
		existing_item.kind = kind
		existing_item.subject_runtime_id = subject_runtime_id
		existing_item.object_runtime_id = object_runtime_id
		existing_item.topic = topic
		existing_item.value_tier = value_tier
		existing_item.precision = precision
		existing_item.summary = summary
		existing_item.source_code = source_code
		existing_item.acquired_sim_tick = earliest_acquired
		existing_item.expires_sim_tick = earliest_acquired + lifetime
		existing_item.read_by_decision = false
		return existing_item
	var item: Variant = INFO_ITEM_SCRIPT.new()
	item.runtime_id = runtime_id
	item.character_runtime_id = owner_character_runtime_id
	item.kind = kind
	item.subject_runtime_id = subject_runtime_id
	item.object_runtime_id = object_runtime_id
	item.topic = topic
	item.value_tier = value_tier
	item.precision = precision
	item.summary = summary
	item.merge_key = merge_key
	item.source_code = source_code
	item.acquired_sim_tick = sim_tick
	item.expires_sim_tick = sim_tick + INFO_ITEM_SCRIPT.lifetime_ticks(value_tier)
	info_items.append(item)
	_enforce_capacity(sim_tick)
	return item


# 5C：过期清理（惰性：读取/新增时或显式调用）。
func expire_due(sim_tick: int) -> void:
	var expired: Array[RefCounted] = []
	for item: RefCounted in info_items:
		if int(item.expires_sim_tick) >= 0 and sim_tick > int(item.expires_sim_tick):
			expired.append(item)
	for item: RefCounted in expired:
		info_items.erase(item)


# 5C：容量治理——超限时先淘汰过期项，再按（价值层降序、获取时间新->旧）淘汰低价值旧条目。
func _enforce_capacity(sim_tick: int) -> void:
	expire_due(sim_tick)
	if info_items.size() <= MAX_INFO_ITEMS:
		return
	var tier_rank := {&"negligible": 0, &"low": 1, &"medium": 2, &"high": 3, &"extreme": 4}
	info_items.sort_custom(func(a: RefCounted, b: RefCounted) -> bool:
		var a_rank := int(tier_rank.get(a.value_tier, 1))
		var b_rank := int(tier_rank.get(b.value_tier, 1))
		if a_rank != b_rank:
			return a_rank > b_rank
		if int(a.acquired_sim_tick) != int(b.acquired_sim_tick):
			return int(a.acquired_sim_tick) > int(b.acquired_sim_tick)
		# 全序兜底（存读档等价性铁律）：sort_custom 非稳定，同(价值层,获取时间)条目若不补 runtime_id 兜底，
		# 淘汰末位的结果会随内存插入序漂移 → 连续运行(插入序)与读档恢复(存档序)淘汰不同条目 →
		# 同一角色 info_items 集合分歧 → 5+5≠10。runtime_id 小的优先保留，使淘汰结果确定。
		return int(a.runtime_id) < int(b.runtime_id)
	)
	while info_items.size() > MAX_INFO_ITEMS:
		info_items.pop_back()


func get_info_items_ordered() -> Array[RefCounted]:
	var result: Array[RefCounted] = info_items.duplicate()
	result.sort_custom(func(a: RefCounted, b: RefCounted) -> bool: return int(a.runtime_id) < int(b.runtime_id))
	return result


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
	var seen_items: Dictionary = {}
	for item: RefCounted in info_items:
		errors.append_array(item.validate("%s人物认知" % context))
		if item.runtime_id <= 0 or seen_items.has(item.runtime_id):
			errors.append("%s认知InfoItem包含非法或重复运行ID。" % context)
		seen_items[item.runtime_id] = true
	return errors


func to_canonical_dict() -> Dictionary:
	var canonical_items: Array[Dictionary] = []
	for item: RefCounted in get_info_items_ordered():
		canonical_items.append(item.to_canonical_dict())
	return {
		"info_items": canonical_items,
		"known_cell_runtime_ids": _sorted_copy(known_cell_runtime_ids),
		"known_character_runtime_ids": _sorted_copy(known_character_runtime_ids),
		"known_location_runtime_ids": _sorted_copy(known_location_runtime_ids),
		"known_organization_runtime_ids": _sorted_copy(known_organization_runtime_ids),
		"known_route_runtime_ids": _sorted_copy(known_route_runtime_ids),
		"version": version,
	}


func _add_unique(values: Array[int], runtime_id: int) -> void:
	if runtime_id > 0 and not values.has(runtime_id):
		values.append(runtime_id)
		# 存读档等价性铁律：known_* 集合在 to_canonical_dict 中按升序序列化，
		# 但内存中若按插入序维护，连续运行（插入序）与读档恢复（升序）会得出不同迭代序，
		# 而 _plunder_need_definition 等按"首个命中"取首元素 → 同世界不同 holder/定义 → 5+5≠10。
		# 故内存中即保持升序，使 运行态 == 存档态 == 恢复态。
		values.sort()


func _sorted_copy(values: Array[int]) -> Array[int]:
	var result: Array[int] = values.duplicate()
	result.sort()
	return result
