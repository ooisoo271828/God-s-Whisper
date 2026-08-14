class_name CultivationStageBookService
extends RefCounted

const QUALIFICATION_COUNT: int = 4

var _technique_by_chapter: Dictionary = {}
var _chapter_by_technique: Dictionary = {}
var _all_chapters_by_technique: Dictionary = {}  # 功法 -> [全部 chapter_id]（按章节序），W6 全章掌握判定用
var _realm_rank: Dictionary = {}
var _realm_by_rank: Dictionary = {}
var _path_max_rank: Dictionary = {}
var _pools: Dictionary = {}


func _init(catalog: ConfigCatalog = null) -> void:
	if catalog == null:
		return
	for row: Dictionary in catalog.get_csv_rows(&"realms"):
		_realm_rank[StringName(row["realm_id"])] = int(row["rank"])
		_realm_by_rank[int(row["rank"])] = StringName(row["realm_id"])
	for row: Dictionary in catalog.get_csv_rows(&"paths"):
		_path_max_rank[StringName(row["path_id"])] = int(_realm_rank.get(StringName(row["max_realm_id"]), 0))
	var technique_by_id: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"technique_definitions"):
		technique_by_id[StringName(row["technique_id"])] = row
	for row: Dictionary in catalog.get_csv_rows(&"technique_chapters"):
		var technique_id := StringName(row["technique_id"])
		var chapter_id := StringName(row["chapter_id"])
		var technique: Dictionary = technique_by_id.get(technique_id, {})
		if technique.is_empty():
			continue
		_technique_by_chapter[chapter_id] = technique
		if not _chapter_by_technique.has(technique_id):
			_chapter_by_technique[technique_id] = chapter_id
		if not _all_chapters_by_technique.has(technique_id):
			_all_chapters_by_technique[technique_id] = []
		_all_chapters_by_technique[technique_id].append(chapter_id)
	for row: Dictionary in catalog.get_csv_rows(&"stage_book_pool_entries"):
		var technique_id := StringName(row["technique_id"])
		if not _chapter_by_technique.has(technique_id):
			continue
		var key := _pool_key(StringName(row["path_id"]), StringName(row["target_realm_id"]))
		if not _pools.has(key):
			_pools[key] = []
		_pools[key].append({
			"chapter_id": StringName(_chapter_by_technique[technique_id]),
			"technique_id": technique_id,
			"sort_order": int(row["sort_order"]),
		})
	for key: String in _pools:
		(_pools[key] as Array).sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
			return int(left["sort_order"]) < int(right["sort_order"])
		)


func next_realm_id(character: Variant) -> StringName:
	if character == null:
		return &""
	var next_rank := int(_realm_rank.get(character.realm_definition_id, 0)) + 1
	if next_rank > int(_path_max_rank.get(character.path_definition_id, 0)):
		return &""
	var result: StringName = _realm_by_rank.get(next_rank, &"")
	return result if _pools.has(_pool_key(character.path_definition_id, result)) else &""


func current_stage_entries(character: Variant) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if character == null:
		return result
	for entry: Dictionary in _pools.get(_pool_key(character.path_definition_id, next_realm_id(character)), []):
		result.append(entry.duplicate(true))
	return result


# 某章节是否为「本角色当前阶段池缺书」：已掌握全章技术数未达标，且该书章节属于当前阶段池且本人尚未掌握。
# 用于抢书/交易精确化——只在目标书能推进自身成长阶梯时才视为抢夺/交换目标。
func is_current_stage_missing(character: Variant, chapter_id: StringName) -> bool:
	if int(progress(character)["mastered_count"]) >= QUALIFICATION_COUNT:
		return false
	if character.cultivation_state.mastered_chapter_ids.has(chapter_id):
		return false
	return _is_current_stage_chapter(character, chapter_id)


# S7 功法传播门槛：返回章节所属功法的境界 rank（胎息1/练气2/筑基3/紫府4/化神+≥5），未知返回 0。
func realm_rank_of_chapter(chapter_id: StringName) -> int:
	var technique: Dictionary = _technique_by_chapter.get(chapter_id, {})
	if technique.is_empty():
		return 0
	return int(_realm_rank.get(StringName(technique.get("realm_id", "")), 0))


# 章节是否属于角色当前阶段池（任意当前阶段功法的全章之一）。
func _is_current_stage_chapter(character: Variant, chapter_id: StringName) -> bool:
	for entry: Dictionary in current_stage_entries(character):
		if _all_chapters_by_technique.get(StringName(entry["technique_id"]), []).has(chapter_id):
			return true
	return false


# W6 全章掌握口径：一个功法只有"全部章节都掌握"才算 mastered。
# 返回的 mastered_count = 当前阶段池中"全章掌握"的功法数；missing_chapter_ids = 每个未全掌
# 握功法的"下一本未研习章节"（链式顺序：先 1 后 2…，供研习/抢夺/交易目标精确化）。
func progress(character: Variant) -> Dictionary:
	var mastered_lookup: Dictionary = {}
	for chapter_id: StringName in character.cultivation_state.mastered_chapter_ids:
		mastered_lookup[chapter_id] = true
	var seen_tech: Dictionary = {}
	var mastered: Array[StringName] = []
	var missing: Array[StringName] = []
	for entry: Dictionary in current_stage_entries(character):
		var technique_id := StringName(entry["technique_id"])
		if seen_tech.has(technique_id):
			continue
		seen_tech[technique_id] = true
		var chs: Array = _all_chapters_by_technique.get(technique_id, [])
		var all_mastered := true
		var next_missing: StringName = &""
		for ch: StringName in chs:
			if not mastered_lookup.has(ch):
				all_mastered = false
				if next_missing == &"":
					next_missing = ch
		if all_mastered:
			mastered.append(technique_id)
		elif next_missing != &"":
			missing.append(next_missing)
	return {
		"next_realm_id": next_realm_id(character),
		"pool_total": mastered.size() + missing.size(),
		"required_count": QUALIFICATION_COUNT,
		"mastered_technique_ids": mastered,
		"mastered_count": mastered.size(),
		"missing_chapter_ids": missing,
	}


func select_accessible_missing_current_stage_book(world_state: WorldState, character: Variant) -> Dictionary:
	var mastered_lookup: Dictionary = {}
	for chapter_id: StringName in character.cultivation_state.mastered_chapter_ids:
		mastered_lookup[chapter_id] = true
	var seen_tech: Dictionary = {}
	for entry: Dictionary in current_stage_entries(character):
		var technique_id := StringName(entry["technique_id"])
		if seen_tech.has(technique_id):
			continue
		seen_tech[technique_id] = true
		# 取该功法"下一本未研习章节"（链式顺序），作为研习目标
		var chs: Array = _all_chapters_by_technique.get(technique_id, [])
		var target: StringName = &""
		for ch: StringName in chs:
			if not mastered_lookup.has(ch):
				target = ch
				break
		if target == &"":
			continue
		for raw_item: Dictionary in world_state.items.to_canonical_array():
			var item: Variant = world_state.items.get_item(int(raw_item["runtime_id"]))
			if _item_available(item) and _item_accessible(world_state, character, item) and item.content_chapter_ids.has(target):
				return {"item_runtime_id": item.runtime_id, "chapter_id": target, "technique_id": technique_id}
	return {}


func select_accessible_missing_compatible_book(world_state: WorldState, character: Variant) -> Dictionary:
	for raw_item: Dictionary in world_state.items.to_canonical_array():
		var item: Variant = world_state.items.get_item(int(raw_item["runtime_id"]))
		if not _item_available(item) or not _item_accessible(world_state, character, item):
			continue
		for chapter_id: StringName in item.content_chapter_ids:
			if not character.cultivation_state.mastered_chapter_ids.has(chapter_id) and chapter_compatible(chapter_id, character):
				return {"item_runtime_id": item.runtime_id, "chapter_id": chapter_id}
	return {}


func chapter_compatible(chapter_id: StringName, character: Variant) -> bool:
	var technique: Dictionary = _technique_by_chapter.get(chapter_id, {})
	if technique.is_empty():
		return false
	var paths: Array[String] = []
	paths.assign(String(technique.get("compatible_path_ids", "")).split("|", false))
	return paths.has(String(character.path_definition_id)) and int(_realm_rank.get(StringName(technique["realm_id"]), 99)) <= int(_realm_rank.get(character.realm_definition_id, 0))


func can_return_to_base_for_missing_book(world_state: WorldState, character: Variant) -> bool:
	var organization: Variant = world_state.organizations.get_organization(character.organization_runtime_id)
	if organization == null or character.location_runtime_id == organization.base_location_runtime_id:
		return false
	var base_id: int = organization.base_location_runtime_id
	if not character.decision_state.cognition.known_location_runtime_ids.has(base_id) or not _base_has_missing_book(world_state, character, base_id):
		return false
	var location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	if location == null:
		return false
	for route_id: int in location.route_runtime_ids:
		if not character.decision_state.cognition.known_route_runtime_ids.has(route_id):
			continue
		var route: Variant = world_state.map_state.get_route(route_id)
		if route != null and (route.from_location_runtime_id == base_id or route.to_location_runtime_id == base_id):
			return true
	return false


func blocker_code(world_state: WorldState, character: Variant) -> StringName:
	var status := progress(character)
	if StringName(status["next_realm_id"]).is_empty():
		return &"no_next_realm"
	if int(status["mastered_count"]) < QUALIFICATION_COUNT:
		if not select_accessible_missing_current_stage_book(world_state, character).is_empty():
			return &"current_stage_book_ready_to_study"
		if can_return_to_base_for_missing_book(world_state, character):
			return &"current_stage_book_at_base"
		return &"current_stage_book_unavailable"
	if character.cultivation_state.substage_index != 3:
		return &"substage_not_late"
	if character.cultivation_state.progress_to_next_realm < 8000:
		return &"realm_progress_insufficient"
	if not _owns_available_core(world_state, character):
		return &"breakthrough_core_missing"
	if character.vital_state.health < 80:
		return &"health_insufficient"
	return &"breakthrough_ready"


func _base_has_missing_book(world_state: WorldState, character: Variant, base_id: int) -> bool:
	for entry: Dictionary in current_stage_entries(character):
		var chapter_id := StringName(entry["chapter_id"])
		if character.cultivation_state.mastered_chapter_ids.has(chapter_id):
			continue
		for raw_item: Dictionary in world_state.items.to_canonical_array():
			var item: Variant = world_state.items.get_item(int(raw_item["runtime_id"]))
			if not _item_available(item) or not item.content_chapter_ids.has(chapter_id):
				continue
			if item.location_runtime_id == base_id:
				return true
			if item.container_item_runtime_id > 0:
				var container: Variant = world_state.items.get_item(item.container_item_runtime_id)
				if container != null and container.location_runtime_id == base_id:
					return true
	return false


func _owns_available_core(world_state: WorldState, character: Variant) -> bool:
	for item: Variant in world_state.items.get_items_owned_by(character.runtime_id):
		if String(item.definition_id).begins_with("item_realm_core") and _item_available(item):
			return true
	return false


func _item_available(item: Variant) -> bool:
	return item != null and item.reserved_job_runtime_id <= 0 and item.reserved_trade_runtime_id <= 0


func _item_accessible(world_state: WorldState, character: Variant, item: Variant) -> bool:
	if item.owner_character_runtime_id == character.runtime_id or item.location_runtime_id == character.location_runtime_id:
		return true
	if item.container_item_runtime_id > 0:
		var container: Variant = world_state.items.get_item(item.container_item_runtime_id)
		return container != null and (container.owner_character_runtime_id == character.runtime_id or container.location_runtime_id == character.location_runtime_id)
	return false


func _pool_key(path_id: StringName, target_realm_id: StringName) -> String:
	return "%s|%s" % [String(path_id), String(target_realm_id)]
