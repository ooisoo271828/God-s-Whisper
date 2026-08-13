class_name NodeDropService
extends RefCounted

## 节点掉落池经济（2026-08-08 范式重做）。
## 范式：随机掉落池 + 群组共享表 + 成功触发产出 + 次数上限耗尽消失 + 宏观期望可控。
## 本服务负责"成功执行一次采集/挑战"后的产出抽取与次数消耗：
##   - 两段式抽取：common 档按 weight 加权必出 1 条（保底）；uncommon/rare 档按 drop_chance 独立掷骰。
##   - 产出交付给执行单位（owned 物品 或 直接加仙稻），不是丢到地上。
##   - 成功执行后扣除 remaining_uses；归零即枯竭（置 depleted_until_month），由 NodeLifecycleService 负责冷却与重生。

const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const LIFESPAN_PILL_CONFIG := preload("res://src/sim/config/lifespan_pill_config.gd")
const MATERIAL_REALM_MAP := preload("res://src/sim/config/material_realm_map.gd")
const DROP_STREAM: StringName = &"node_drop"

var _group_by_id: Dictionary = {}
var _pools_by_id: Dictionary = {}
var _item_definitions: Dictionary = {}
var _book_ids_by_realm: Dictionary = {}       # 目标境界（突破到 X）-> [book item_id...]
var _book_ids_by_path_realm: Dictionary = {}  # "path_id/目标境界" -> [book item_id...]（路线定向用）
var _chapter_book_by_id: Dictionary = {}  # chapter_id -> book item_id（查境界归属用）


func _init(catalog: ConfigCatalog) -> void:
	for row: Dictionary in catalog.get_csv_rows(&"node_groups"):
		_group_by_id[StringName(row["group_id"])] = row
	for row: Dictionary in catalog.get_csv_rows(&"node_drop_pools"):
		var pool_id: StringName = StringName(row["pool_id"])
		var entries: Array = _pools_by_id.get(pool_id, [])
		entries.append(row)
		_pools_by_id[pool_id] = entries
	for row: Dictionary in catalog.get_csv_rows(&"item_definitions"):
		_item_definitions[StringName(row["item_id"])] = row
	for item_id: StringName in _item_definitions.keys():
		var definition: Dictionary = _item_definitions[item_id]
		for raw_chapter: String in String(definition.get("content_chapter_ids", "")).split("|", false):
			_chapter_book_by_id[StringName(raw_chapter)] = item_id

	# 功法书池以 stage_book_pool_entries 为权威来源（2026-08-09 修正）。
	# 【曾经的坑】旧实现按 technique_definitions.realm_id 建池，但两张表的"境界"语义差一阶：
	#   technique_definitions.realm_id      = 该技法**修习于**哪个境界
	#   stage_book_pool_entries.target_realm_id = 该书助你**突破到**哪个境界（= 前者的下一阶）
	# node_drop_pools.payload_ref 用的是"突破到 X"语义（tier C 掉 realm_qi_refining 供胎息修士用），
	# 旧实现却按"修习于 X"取书，导致每本掉落书都高一阶：
	# 实测 26 本掉落书目标境界全是筑基(21)/紫府(5)，而人口压在胎息(20)/炼气(13)，有效命中仅 4/26。
	# 直接以权威表建 (道途 × 目标境界) 索引，语义唯一，不再有换算歧义。
	for row: Dictionary in catalog.get_csv_rows(&"stage_book_pool_entries"):
		var book_id: StringName = StringName(row["book_item_id"])
		var target_realm: StringName = StringName(row["target_realm_id"])
		var pool: Array = _book_ids_by_realm.get(target_realm, [])
		if not pool.has(book_id):
			pool.append(book_id)
		_book_ids_by_realm[target_realm] = pool
		var path_key: StringName = _path_realm_key(StringName(row["path_id"]), target_realm)
		var path_pool: Array = _book_ids_by_path_realm.get(path_key, [])
		if not path_pool.has(book_id):
			path_pool.append(book_id)
		_book_ids_by_path_realm[path_key] = path_pool


## 抽取一次掉落并交付：返回 {"items": [item_state...], "rice": int, "dropped_entry_ids": [...]}。
## 要求调用方在"成功执行"后调用，失败/打断不得调用本方法。
func roll(world_state: WorldState, location: Variant, character: Variant) -> Dictionary:
	var group: Dictionary = _group_by_id.get(StringName(location.node_group_id), {})
	if group.is_empty():
		return {"items": [], "rice": 0, "dropped_entry_ids": [], "errors": ["node_group_missing"]}
	var pool_id: StringName = StringName(group["pool_id"])
	var entries: Array = _pools_by_id.get(pool_id, [])
	var created: Array[Variant] = []
	var rice_total: int = 0
	var dropped: Array[String] = []
	# 段1：保底档——common 条目按 weight 加权抽 1 条必出。
	var common: Array[Dictionary] = []
	var total_weight: int = 0
	for row: Dictionary in entries:
		if StringName(row["rarity"]) == &"common":
			common.append(row)
			total_weight += int(row.get("weight", 0))
	if not common.is_empty() and total_weight > 0:
		var pick := world_state.random_streams.next_int_range(&"node_drop", 0, total_weight)
		for row: Dictionary in common:
			pick -= int(row.get("weight", 0))
			if pick < 0:
				rice_total += _apply_drop(world_state, row, character, created, dropped)
				break
	# 段2：稀有档——uncommon/rare 条目按 drop_chance 独立掷骰。
	for row: Dictionary in entries:
		var rarity: StringName = StringName(row["rarity"])
		if rarity != &"uncommon" and rarity != &"rare":
			continue
		var chance_text: String = String(row.get("drop_chance", ""))
		if chance_text.is_empty():
			continue
		var chance: float = float(chance_text)
		var roll_value: float = float(world_state.random_streams.next_u32(&"node_drop") % 1000) / 1000.0
		if roll_value < chance:
			rice_total += _apply_drop(world_state, row, character, created, dropped)
	return {"items": created, "rice": rice_total, "dropped_entry_ids": dropped}


## 成功执行后扣除一次次数；归零置枯竭冷却。
func consume_use(world_state: WorldState, location: Variant, group: Dictionary = {}) -> bool:
	if location == null:
		return false
	if location.remaining_uses <= 0:
		return false
	location.remaining_uses -= 1
	if location.remaining_uses <= 0:
		var cooldown: int = int(group.get("respawn_cooldown_months", 12)) if not group.is_empty() else 12
		var month_index: int = int(world_state.flow_state.month_index)
		location.depleted_until_month = month_index + cooldown
	return true


func get_group(location: Variant) -> Dictionary:
	if location == null:
		return {}
	return _group_by_id.get(StringName(location.node_group_id), {})


## 按 drop 条目交付：rice 直接入仙稻（返回仙稻增量）；item 生成己有物品；book_realm 抽一部该境界功法书（软过滤重复）。
func _apply_drop(world_state: WorldState, row: Dictionary, character: Variant, created: Array[Variant], dropped: Array[String]) -> int:
	var kind: StringName = StringName(row["payload_kind"])
	dropped.append(String(row["entry_id"]))
	var qty_min: int = int(row.get("qty_min", 1))
	var qty_max: int = int(row.get("qty_max", qty_min))
	var quantity: int = qty_min if qty_max <= qty_min else world_state.random_streams.next_int_range(&"node_drop", qty_min, qty_max + 1)
	if kind == &"rice":
		character.cultivation_state.immortal_rice_units += quantity
		return quantity
	var item_definition_id: StringName
	if kind == &"item":
		item_definition_id = StringName(row["payload_ref"])
	elif kind == &"book_realm":
		item_definition_id = _pick_book_for_realm(world_state, character, StringName(row["payload_ref"]))
	elif kind == &"book_realm_relative":
		# W2（R0）：按操作者境界相对抽书——primary=next_realm(突破到X)书，secondary=+1 阶书。
		item_definition_id = _pick_relative_book(world_state, character, StringName(row["payload_ref"]))
	elif kind == &"item_realm_relative":
		# W3（R3）：按操作者境界相对抽材料——pill_current=当前境界破关丹，core_next=下一境界晋升核心。
		item_definition_id = _pick_relative_material(world_state, character, StringName(row["payload_ref"]))
	else:
		return 0
	if item_definition_id == &"":
		return 0
	# 2026-08-12 缺陷#3 修正：可堆叠物品（灵石）掉落入包时合并到已有堆，避免 890 灵石散成 125 个
	# 单堆 2-3 颗的小堆导致「单堆≥10」交易支付条件永不满足。
	if item_definition_id == &"item_spirit_stone":
		for existing: Variant in world_state.items.get_items_owned_by(character.runtime_id):
			if existing.definition_id == item_definition_id and existing.reserved_job_runtime_id <= 0 and existing.reserved_trade_runtime_id <= 0:
				existing.quantity += quantity
				return 0
	var item := ITEM_SCRIPT.new()
	item.runtime_id = world_state.allocate_runtime_id()
	item.definition_id = item_definition_id
	item.quantity = quantity
	item.owner_character_runtime_id = character.runtime_id
	item.claimant_kind = &"character"
	item.claimant_runtime_id = character.runtime_id
	var definition: Dictionary = _item_definitions.get(item_definition_id, {})
	item.is_stackable = bool(definition.get("is_stackable", false))
	item.max_stack = int(definition.get("max_stack", 1))
	item.container_capacity = int(definition.get("container_capacity", 0))
	for raw_chapter: String in String(definition.get("content_chapter_ids", "")).split("|", false):
		item.content_chapter_ids.append(StringName(raw_chapter))
	item.created_sim_tick = world_state.absolute_sim_tick
	world_state.items.add(item)
	created.append(item)
	# 寿元丹认知价值（req ④ 找/抢/用/战）：掉落即成为高价值认知事件。
	# - 获得者直接获得"识得"档知识（亲手所得，比传闻更可靠）。
	# - 于掉落地点注入"关键"级传闻，同地点他人可听闻并对该丹获得"听闻"档知识，
	#   进而沿行为链产生寻找/抢夺动机（_wants_item 已将其列为抢夺目标）。
	if LIFESPAN_PILL_CONFIG.is_lifespan_pill(item_definition_id):
		if character.knowledge_state != null:
			character.knowledge_state.gain_knowledge(
				&"item", item_definition_id, character.knowledge_state.LEVEL_KNOWN,
				&"lifespan_pill_acquire", world_state.absolute_sim_tick
			)
		if world_state.rumor_fields != null and character.location_runtime_id > 0:
			var field: Variant = world_state.rumor_fields.get_or_create_field(int(character.location_runtime_id))
			field.add_rumor(
				&"lifespan_pill_dropped", character.runtime_id, 0, item.runtime_id,
				world_state.absolute_sim_tick, &"critical", "有人在此获得寿元丹"
			)
	return 0


## (道途, 目标境界) 定向书池的键。
func _path_realm_key(path_id: StringName, realm_id: StringName) -> StringName:
	return StringName(String(path_id) + "/" + String(realm_id))


## W2（R0）：按操作者境界相对抽书。offset_key="primary"→next_realm(突破到X)书；
## "secondary"→+1 阶书。已达顶（紫府）无更高境界 → 返回空（不掉书）。
func _pick_relative_book(world_state: WorldState, character: Variant, offset_key: StringName) -> StringName:
	var current_realm: StringName = StringName(character.realm_definition_id)
	var offset: int = 1 if offset_key == &"primary" else 2
	var target_realm: StringName = MATERIAL_REALM_MAP.realm_by_rank(MATERIAL_REALM_MAP.realm_rank(current_realm) + offset)
	if target_realm.is_empty():
		return &""
	return _pick_book_for_realm(world_state, character, target_realm)


## W3（R3）：按操作者境界相对抽突破材料。key="pill_current"→当前境界破关丹；
## "core_next"→下一境界晋升核心（已达顶境无下一阶核心 → 返回空，不掉核心）。
func _pick_relative_material(world_state: WorldState, character: Variant, key: StringName) -> StringName:
	var current_realm: StringName = StringName(character.realm_definition_id)
	if key == &"pill_current":
		return MATERIAL_REALM_MAP.pill_for_realm(current_realm)
	var next_realm: StringName = MATERIAL_REALM_MAP.next_realm_of(current_realm)
	return MATERIAL_REALM_MAP.core_for_next_realm(next_realm)


## 为该**目标境界**（突破到 X）抽一部功法书。realm_id 取自 node_drop_pools.payload_ref。
## 路线定向（2026-08-09）：优先抽"本人道途 × 该目标境界"的书；该组合无书才回退同目标境界全池。
## 动机：旧实现从全境界池（16~45 本）盲抽，命中本人道途的期望仅 ~0.28，实测有效掉书为 0。
## 已知内容缺口：18 个 (道途×目标境界) 组合中 6 个为空（寒渊水/流云符缺筑基档；
## 赤霄火/寒渊水/流云符/玄月体缺紫府档），这些会回退到同目标境界全池——境界仍对，道途可能不符。
## 池内再优先角色尚未精通的（按章节过滤）；全部精通则在该池内随机。
func _pick_book_for_realm(world_state: WorldState, character: Variant, realm_id: StringName) -> StringName:
	var pool: Array = []
	var path_id: StringName = StringName(character.path_definition_id)
	if path_id != &"":
		pool = _book_ids_by_path_realm.get(_path_realm_key(path_id, realm_id), [])
	if pool.is_empty():
		pool = _book_ids_by_realm.get(realm_id, [])
	if pool.is_empty():
		return &""
	var mastered: Dictionary = {}
	for chapter_id: StringName in character.cultivation_state.mastered_chapter_ids:
		mastered[chapter_id] = true
	var candidates: Array = []
	for book_id: Variant in pool:
		var definition: Dictionary = _item_definitions.get(StringName(book_id), {})
		var unmastered := false
		for raw_chapter: String in String(definition.get("content_chapter_ids", "")).split("|", false):
			if not mastered.has(StringName(raw_chapter)):
				unmastered = true
				break
		if unmastered:
			candidates.append(book_id)
	if candidates.is_empty():
		candidates = pool
	var index: int = world_state.random_streams.next_int_range(&"node_drop", 0, candidates.size())
	return StringName(candidates[index])
