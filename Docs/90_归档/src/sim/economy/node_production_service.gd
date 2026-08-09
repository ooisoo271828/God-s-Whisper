class_name NodeProductionService
extends RefCounted

# 节点再生产出服务（#95）
# 设计原则（已与制作人确认，呼应批次6方案第355行）：
#   功法书/突破材料的「主投放路径」= 资源点(中低端) + 挑战点(中高端) 的可持续再生产出网络。
#   所有调参（node_tier / resource_share / challenge_share / rotation_years / 年投放量）来自
#   economy_model 已拟合输出，落于 data/tables/node_production_*.csv，本服务不写魔数。
#   投放方式：按 rotation_years 周期轮换，在 tier 匹配节点上生成「无主」书/材料 WorldItem，
#   单节点在产未取上限 = NODE_CAPACITY（防物品无限堆积）。不新增任何持久字段。

const BOOK_TABLE_ID := &"node_production_book"
const MATERIAL_TABLE_ID := &"node_production_material"
const NODE_CAPACITY := 6
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const MINUTES_PER_STANDARD_MONTH: int = 30 * 1440

var _book_rows: Array[Dictionary] = []
var _material_rows: Array[Dictionary] = []
# realm(StringName) -> Array[StringName] 该境界可投放的功法书 item_id 池
var _book_pool_by_realm: Dictionary = {}
var _book_cursor: int = 0
# item_id(StringName) -> 该行 item_definitions 字典（仿 bootstrap 做法，避免 world_state 无取定义 API）
var _item_definitions: Dictionary = {}


func _init(catalog: ConfigCatalog) -> void:
	_book_rows = catalog.get_csv_rows(BOOK_TABLE_ID)
	_material_rows = catalog.get_csv_rows(MATERIAL_TABLE_ID)
	for row in catalog.get_csv_rows(&"item_definitions"):
		_item_definitions[StringName(row["item_id"])] = row
	_build_book_pool(catalog)


func _build_book_pool(catalog: ConfigCatalog) -> void:
	# 技法 -> 境界
	var technique_realm: Dictionary = {}
	for row in catalog.get_csv_rows(&"technique_definitions"):
		technique_realm[StringName(row.get("technique_id", ""))] = StringName(row.get("realm_id", ""))
	for row in catalog.get_csv_rows(&"item_definitions"):
		var item_id: String = String(row.get("item_id", ""))
		if not item_id.begins_with("item_book_b2_"):
			continue
		if String(row.get("item_category", "")) != "technique_manual":
			continue
		var hash := item_id.trim_prefix("item_book_b2_")
		var technique_id := StringName("technique_b2_" + hash)
		var realm: StringName = technique_realm.get(technique_id, &"")
		if realm == &"":
			continue
		if not _book_pool_by_realm.has(realm):
			_book_pool_by_realm[realm] = []
		(_book_pool_by_realm[realm] as Array).append(StringName(item_id))


func process_month(world_state: WorldState) -> Dictionary:
	var errors: Array[String] = []
	var event_specs: Array[Dictionary] = []
	var month_index: int = int(world_state.flow_state.month_index)

	# 收集节点地点（资源点 / 挑战点）
	var resource_nodes: Array[Variant] = []
	var challenge_nodes: Array[Variant] = []
	for loc_id in world_state.map_state.get_all_location_runtime_ids():
		var loc: Variant = world_state.map_state.get_location(loc_id)
		if loc == null:
			continue
		if loc.location_type == &"resource_site":
			resource_nodes.append(loc)
		elif loc.location_type == &"challenge_site":
			challenge_nodes.append(loc)

	for row in _book_rows:
		var rotation_months: int = int(float(row["rotation_years"]) * 12.0)
		if rotation_months <= 0:
			rotation_months = 1
		if month_index % rotation_months != 0:
			continue
		_produce_books(world_state, row, resource_nodes, challenge_nodes, errors)

	for row in _material_rows:
		var rotation_months: int = int(float(row["rotation_years"]) * 12.0)
		if rotation_months <= 0:
			rotation_months = 1
		if month_index % rotation_months != 0:
			continue
		_produce_materials(world_state, row, resource_nodes, challenge_nodes, errors)

	return {"errors": errors, "event_specs": event_specs}


func _tier_tag(tier_letter: String, is_challenge: bool) -> StringName:
	var prefix := "resource_tier_" if not is_challenge else "challenge_tier_"
	return StringName(prefix + tier_letter.to_lower())


func _nodes_of_tier(nodes: Array[Variant], tag: StringName) -> Array[Variant]:
	var out: Array[Variant] = []
	for loc in nodes:
		if loc.content_tags.has(tag):
			out.append(loc)
	return out


func _unclaimed_count_at(world_state: WorldState, location_runtime_id: int) -> int:
	var count := 0
	for item in world_state.items.get_items_at_location(location_runtime_id):
		if int(item.owner_character_runtime_id) == 0:
			count += 1
	return count


func _produce_books(world_state: WorldState, row: Dictionary, resource_nodes: Array[Variant], challenge_nodes: Array[Variant], errors: Array[String]) -> void:
	var realm: StringName = StringName(row["book_realm_id"])
	var pool: Array = _book_pool_by_realm.get(realm, [])
	if pool.is_empty():
		errors.append("节点再生产出：境界 %s 无可投放功法书池。" % String(realm))
		return
	var total: int = int(ceil(float(row["annual_new_books"]) * float(row["rotation_years"])))
	if total <= 0:
		return
	var to_resource: int = int(ceil(float(row["resource_share"]) * float(total)))
	var to_challenge: int = total - to_resource

	var res_tag := _tier_tag(String(row["node_tier"]), false)
	var res_nodes := _nodes_of_tier(resource_nodes, res_tag)
	if not res_nodes.is_empty() and to_resource > 0:
		_spawn_books_at(world_state, res_nodes, pool, to_resource, realm)

	var ch_tag := _tier_tag(String(row["node_tier"]), true)
	var ch_nodes := _nodes_of_tier(challenge_nodes, ch_tag)
	if not ch_nodes.is_empty() and to_challenge > 0:
		_spawn_books_at(world_state, ch_nodes, pool, to_challenge, realm)


func _spawn_books_at(world_state: WorldState, nodes: Array[Variant], pool: Array, count: int, realm: StringName) -> void:
	var remaining := count
	var guard := 0
	var max_guard := count * nodes.size() + nodes.size() + 1
	while remaining > 0 and guard < max_guard:
		guard += 1
		var added_this_pass := 0
		for loc in nodes:
			if remaining <= 0:
				break
			if _unclaimed_count_at(world_state, int(loc.runtime_id)) >= NODE_CAPACITY:
				continue
			var book_id: StringName = StringName(pool[_book_cursor % pool.size()])
			_book_cursor += 1
			_spawn_item(world_state, book_id, int(loc.runtime_id))
			remaining -= 1
			added_this_pass += 1
		if added_this_pass == 0:
			break


func _produce_materials(world_state: WorldState, row: Dictionary, resource_nodes: Array[Variant], challenge_nodes: Array[Variant], errors: Array[String]) -> void:
	var item_id: StringName = StringName(row["material_item_id"])
	var total: int = int(ceil(float(row["target_yearly_supply"]) * float(row["rotation_years"])))
	if total <= 0:
		return
	var to_resource: int = int(ceil(float(row["resource_share"]) * float(total)))
	var to_challenge: int = total - to_resource

	var res_tag := _tier_tag(String(row["node_tier"]), false)
	var res_nodes := _nodes_of_tier(resource_nodes, res_tag)
	if not res_nodes.is_empty() and to_resource > 0:
		_spawn_materials_at(world_state, res_nodes, item_id, to_resource)

	var ch_tag := _tier_tag(String(row["node_tier"]), true)
	var ch_nodes := _nodes_of_tier(challenge_nodes, ch_tag)
	if not ch_nodes.is_empty() and to_challenge > 0:
		_spawn_materials_at(world_state, ch_nodes, item_id, to_challenge)


func _spawn_materials_at(world_state: WorldState, nodes: Array[Variant], item_id: StringName, count: int) -> void:
	var remaining := count
	var guard := 0
	var max_guard := count * nodes.size() + nodes.size() + 1
	while remaining > 0 and guard < max_guard:
		guard += 1
		var added_this_pass := 0
		for loc in nodes:
			if remaining <= 0:
				break
			if _unclaimed_count_at(world_state, int(loc.runtime_id)) >= NODE_CAPACITY:
				continue
			_spawn_item(world_state, item_id, int(loc.runtime_id))
			remaining -= 1
			added_this_pass += 1
		if added_this_pass == 0:
			break


func _spawn_item(world_state: WorldState, item_definition_id: StringName, location_runtime_id: int) -> void:
	var item := ITEM_SCRIPT.new()
	item.runtime_id = world_state.allocate_runtime_id()
	item.definition_id = item_definition_id
	item.location_runtime_id = location_runtime_id
	item.owner_character_runtime_id = 0
	item.claimant_kind = &"unowned"
	item.claimant_runtime_id = 0
	var definition: Dictionary = _item_definitions.get(item_definition_id, {})
	item.is_stackable = bool(definition.get("is_stackable", false))
	item.max_stack = int(definition.get("max_stack", 1))
	item.container_capacity = int(definition.get("container_capacity", 0))
	item.created_sim_tick = world_state.absolute_sim_tick
	world_state.items.add(item)
