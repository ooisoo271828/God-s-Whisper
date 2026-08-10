class_name RealmCatalogKnowledgeService
extends RefCounted

# 境界目录知识（「本境界知识库」）
#
# 设计意图：修行者踏入某个境界，就该天然认得这一层修行所需的物事——
# 助他往上走的阶段功法书、小境突破材料、大境晋升材料。这不是稀有情报，
# 而是修行常识。给到 LEVEL_KNOWN(2)「识得」即可：认得出是什么，
# 但不到 LEVEL_FAMILIAR(3)「熟知」，窥探他人储物时只能 detected 不能 identified，
# 留出成长空间。
#
# 授予时机有两处，共用本服务保证口径一致：
#   1. 世界初始化时按角色初始境界授予（游戏不设「凡人→胎息」突破，
#      故胎息知识库必须出生自带，否则胎息单位终身无目录知识）。
#   2. 突破成功进入新境界时按新境界授予。
#
# ★ 三表口径（极易混用，改动前必读）：
#   - minor_breakthrough_requirements.realm_id        = 持有者「当前所处」境界
#   - major_breakthrough_recipe_entries.target_realm_id = 「突破到」哪个境界
#   - stage_book_pool_entries.target_realm_id          = 「突破到」哪个境界
#   因此「处于境界 X」的知识库 =
#     minor(realm_id == X) + major(target == next(X)) + books(target == next(X)) + 通用物
#   若误按 target == X 取书，会发一叠「刚用完的旧书」，等于无效。

const DEFAULT_GRANT_LEVEL: int = 2  # CharacterKnowledgeState.LEVEL_KNOWN

var _books_by_holder_realm: Dictionary = {}  # StringName -> Array[StringName]
var _items_by_holder_realm: Dictionary = {}  # StringName -> Array[StringName]
var _universal_items: Array[StringName] = []
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	if catalog == null:
		_errors.append("境界目录知识服务缺少配置目录。")
		return

	# 1) 境界序 → next(X)
	var rank_of: Dictionary = {}
	var realm_by_rank: Dictionary = {}
	var realm_order: Array[StringName] = []
	for row: Dictionary in catalog.get_csv_rows(&"realms"):
		var rid := StringName(row["realm_id"])
		var rk := int(row["rank"])
		rank_of[rid] = rk
		realm_by_rank[rk] = rid
		realm_order.append(rid)
	var next_realm: Dictionary = {}
	for rid: StringName in realm_order:
		var nr: StringName = realm_by_rank.get(int(rank_of[rid]) + 1, &"")
		if nr != &"":
			next_realm[rid] = nr

	# 2) 按「突破到」聚合：阶段书 / 大境材料
	var books_by_target: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"stage_book_pool_entries"):
		var tgt := StringName(row.get("target_realm_id", ""))
		var book_id := StringName(row.get("book_item_id", ""))
		if tgt == &"" or book_id == &"":
			continue
		_append_unique(books_by_target, tgt, book_id)

	var major_by_target: Dictionary = {}
	var recipe_materials: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"major_breakthrough_recipe_entries"):
		var tgt2 := StringName(row.get("target_realm_id", ""))
		var mat := StringName(row.get("material_item_id", ""))
		if tgt2 == &"" or mat == &"":
			continue
		_append_unique(major_by_target, tgt2, mat)
		recipe_materials[mat] = true

	# 3) 按「当前所处」聚合：小境材料
	var minor_by_holder: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"minor_breakthrough_requirements"):
		var hold := StringName(row.get("realm_id", ""))
		var mat2 := StringName(row.get("material_item_id", ""))
		if hold == &"" or mat2 == &"":
			continue
		_append_unique(minor_by_holder, hold, mat2)
		recipe_materials[mat2] = true

	# 4) 通用突破物（不挂任何配方，如破关丹 / 晋升核心）：人人识得
	for row: Dictionary in catalog.get_csv_rows(&"item_definitions"):
		var def_id := StringName(row["item_id"])
		var cat := String(row.get("item_category", ""))
		if cat != "breakthrough_material" and cat != "realm_breakthrough_material":
			continue
		if recipe_materials.has(def_id):
			continue
		_universal_items.append(def_id)

	# 5) 归一到「持有者境界」索引
	for rid2: StringName in realm_order:
		var nxt: StringName = next_realm.get(rid2, &"")
		var books: Array[StringName] = []
		var items: Array[StringName] = []
		if nxt != &"":
			for b: StringName in books_by_target.get(nxt, [] as Array[StringName]):
				books.append(b)
			for m: StringName in major_by_target.get(nxt, [] as Array[StringName]):
				items.append(m)
		for m2: StringName in minor_by_holder.get(rid2, [] as Array[StringName]):
			if not items.has(m2):
				items.append(m2)
		_books_by_holder_realm[rid2] = books
		_items_by_holder_realm[rid2] = items


func get_errors() -> Array[String]:
	return _errors.duplicate()


# 授予某人「所处境界 realm_id」对应的目录知识。返回新增/提档的条目数。
func grant_for_realm(world_state: WorldState, character: Variant, realm_id: StringName, source: StringName) -> int:
	if character == null or character.knowledge_state == null or realm_id == &"":
		return 0
	var ks: Variant = character.knowledge_state
	var tick: int = 0
	if world_state != null:
		tick = world_state.absolute_sim_tick
	var before: int = ks.get_entry_count()
	for book_id: StringName in _books_by_holder_realm.get(realm_id, [] as Array[StringName]):
		ks.gain_knowledge(&"technique", book_id, DEFAULT_GRANT_LEVEL, source, tick)
	for def_id: StringName in _items_by_holder_realm.get(realm_id, [] as Array[StringName]):
		ks.gain_knowledge(&"item", def_id, DEFAULT_GRANT_LEVEL, source, tick)
	for uni_id: StringName in _universal_items:
		ks.gain_knowledge(&"item", uni_id, DEFAULT_GRANT_LEVEL, source, tick)
	return ks.get_entry_count() - before


func get_catalog_size(realm_id: StringName) -> int:
	var books: Array = _books_by_holder_realm.get(realm_id, [])
	var items: Array = _items_by_holder_realm.get(realm_id, [])
	return books.size() + items.size() + _universal_items.size()


func _append_unique(bucket: Dictionary, key: StringName, value: StringName) -> void:
	if not bucket.has(key):
		bucket[key] = [] as Array[StringName]
	var arr: Array[StringName] = bucket[key]
	if not arr.has(value):
		arr.append(value)
