class_name WorldBootstrapService
extends RefCounted

const MAP_CELL_STATE_SCRIPT := preload("res://src/sim/state/map/map_cell_state.gd")
const LOCATION_STATE_SCRIPT := preload("res://src/sim/state/map/location_state.gd")
const ROUTE_STATE_SCRIPT := preload("res://src/sim/state/map/route_state.gd")
const CHARACTER_STATE_SCRIPT := preload("res://src/sim/state/characters/character_state.gd")
const CHARACTER_DECISION_STATE_SCRIPT := preload("res://src/sim/state/characters/character_decision_state.gd")
const LONG_TERM_GOAL_STATE_SCRIPT := preload("res://src/sim/state/characters/long_term_goal_state.gd")
const ORGANIZATION_STATE_SCRIPT := preload("res://src/sim/state/organizations/organization_state.gd")
const ORGANIZATION_APPOINTMENT_SCRIPT := preload("res://src/sim/state/organizations/organization_position_appointment_state.gd")
const ORGANIZATION_REPORT_SCRIPT := preload("res://src/sim/state/organizations/organization_report_state.gd")
const ORGANIZATION_AUTHORITY_SCRIPT := preload("res://src/sim/organizations/organization_authority_service.gd")
const ITEM_STATE_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")
const COMBAT_STATE_SERVICE_SCRIPT := preload("res://src/sim/combat/combat_state_service.gd")
const COGNITION_SEEDING := preload("res://src/sim/characters/cognition_seeding_service.gd")
const REALM_CATALOG_KNOWLEDGE_SCRIPT := preload("res://src/sim/characters/realm_catalog_knowledge_service.gd")

const DEFAULT_SCENARIO_FILE_ID: StringName = &"m1_default_scenario"
const CATEGORY_ORDER: Array[String] = ["cells", "locations", "routes", "organizations", "characters", "initial_items"]
# 经济闭环（最小运行闭环）：角色"舒适库存"缓冲，低于此即触发 issue_resource_bottleneck。
# 锚点 economy_model 待定初值，须与 job_scheduler 的消耗/采集常量共同经 1:1:1 诊断调参。
const RESOURCE_TARGET_BUFFER: int = 60
# 批次3 / 3E 对账：宗门开宗底蕴（初始仙稻储备，约 4 个季度工资规模）。
# 让建局早期即可发工资、攒扩地费；稳态收入来自领地生产（territory_production 已对齐模型 45/60/75）。
const FOUNDING_RESERVE_RICE: int = 1500
var _combat_state: RefCounted  # CombatStateService（建局期按境界初始化技能槽）
var _realm_catalog_knowledge: RefCounted  # RealmCatalogKnowledgeService（建局期按初始境界授予本境目录知识）
const ID_FIELDS := {
	"cells": "cell_id",
	"locations": "location_id",
	"routes": "route_id",
	"characters": "character_id",
	"organizations": "organization_id",
	"initial_items": "item_instance_id",
}


func bootstrap(world_state: WorldState, catalog: ConfigCatalog, scenario_file_id: StringName = DEFAULT_SCENARIO_FILE_ID) -> Array[String]:
	var errors: Array[String] = []
	if world_state == null or not world_state.is_initialized:
		return ["建局要求一个已经初始化的WorldState。"]
	if catalog == null or not catalog.has_file(scenario_file_id):
		return ["建局场景配置不存在：%s。" % scenario_file_id]
	var raw_scenario: Variant = catalog.get_json_document(scenario_file_id)
	if not raw_scenario is Dictionary:
		return ["建局场景根节点必须是对象。"]
	var scenario: Dictionary = raw_scenario
	var authority_service: RefCounted = ORGANIZATION_AUTHORITY_SCRIPT.new(catalog)
	errors.append_array(authority_service.get_errors())
	_combat_state = COMBAT_STATE_SERVICE_SCRIPT.new(catalog)
	errors.append_array(_combat_state.get_errors())
	_realm_catalog_knowledge = REALM_CATALOG_KNOWLEDGE_SCRIPT.new(catalog)
	errors.append_array(_realm_catalog_knowledge.get_errors())
	var sorted_entries: Dictionary = {}
	var runtime_ids: Dictionary = {}
	for category: String in CATEGORY_ORDER:
		var entries := _get_sorted_entries(scenario, category, String(ID_FIELDS[category]), errors)
		sorted_entries[category] = entries
		_allocate_runtime_ids(world_state, entries, String(ID_FIELDS[category]), runtime_ids, errors)
	if not errors.is_empty():
		return errors

	world_state.scenario_definition_id = StringName(String(scenario.get("scenario_id", "")))
	var map_config: Dictionary = scenario.get("map", {})
	world_state.map_state.width = int(map_config.get("width", 0))
	world_state.map_state.height = int(map_config.get("height", 0))
	_build_cells(world_state, sorted_entries["cells"], runtime_ids, errors)
	_build_locations(world_state, sorted_entries["locations"], runtime_ids, catalog, errors)
	_build_routes(world_state, sorted_entries["routes"], runtime_ids, errors)
	_build_characters(world_state, sorted_entries["characters"], runtime_ids, errors)
	_build_initial_items(world_state, sorted_entries["initial_items"], sorted_entries["locations"], runtime_ids, catalog, errors)
	_build_organizations(world_state, sorted_entries["organizations"], runtime_ids, authority_service, errors)
	_initialize_m4_material_state(world_state)
	_initialize_character_cognition(world_state)
	if errors.is_empty():
		errors.append_array(_validate_world(world_state))
	if errors.is_empty():
		_record_bootstrapped_event(world_state)
	return errors


func _get_sorted_entries(scenario: Dictionary, category: String, id_field: String, errors: Array[String]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var raw_entries: Variant = scenario.get(category)
	if not raw_entries is Array:
		errors.append("建局场景字段%s必须是数组。" % category)
		return result
	for raw_entry: Variant in raw_entries:
		if not raw_entry is Dictionary:
			errors.append("建局场景%s包含非对象条目。" % category)
			continue
		result.append(raw_entry)
	result.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return String(left.get(id_field, "")) < String(right.get(id_field, ""))
	)
	return result


func _allocate_runtime_ids(world_state: WorldState, entries: Array[Dictionary], id_field: String, runtime_ids: Dictionary, errors: Array[String]) -> void:
	for entry: Dictionary in entries:
		var definition_id := StringName(String(entry.get(id_field, "")))
		if definition_id.is_empty() or runtime_ids.has(definition_id):
			errors.append("建局定义ID为空或跨类别重复：%s。" % definition_id)
			continue
		runtime_ids[definition_id] = world_state.allocate_runtime_id()


func _build_cells(world_state: WorldState, entries: Array[Dictionary], runtime_ids: Dictionary, errors: Array[String]) -> void:
	for entry: Dictionary in entries:
		var cell := MAP_CELL_STATE_SCRIPT.new()
		cell.definition_id = StringName(entry["cell_id"])
		cell.runtime_id = int(runtime_ids[cell.definition_id])
		cell.display_name = String(entry["display_name"])
		cell.x = int(entry["x"])
		cell.y = int(entry["y"])
		cell.abundance = StringName(entry["abundance_tier"])
		cell.owner_organization_runtime_id = _resolve_nullable(entry.get("owner_organization_id"), runtime_ids, "格子%s所属宗门" % cell.definition_id, errors)
		if not world_state.map_state.add_cell(cell):
			errors.append("格子运行状态加入失败：%s。" % cell.definition_id)


func _build_locations(world_state: WorldState, entries: Array[Dictionary], runtime_ids: Dictionary, catalog: ConfigCatalog, errors: Array[String]) -> void:
	var cell_location_count: Dictionary = {}
	# 节点经济：预读群组表，初始化每点 remaining_uses（uses_min~uses_max 确定性随机，避免同步枯竭）。
	var group_rows: Dictionary = {}
	for group_row: Dictionary in catalog.get_csv_rows(&"node_groups"):
		group_rows[StringName(group_row["group_id"])] = group_row
	for entry: Dictionary in entries:
		var location := LOCATION_STATE_SCRIPT.new()
		location.definition_id = StringName(entry["location_id"])
		location.runtime_id = int(runtime_ids[location.definition_id])
		location.display_name = String(entry["display_name"])
		location.location_type = StringName(entry["location_type"])
		location.cell_runtime_id = _resolve(entry["cell_id"], runtime_ids, "地点%s所属格子" % location.definition_id, errors)
		location.is_primary = bool(entry["is_primary"])
		location.node_group_id = StringName(String(entry.get("node_group_id", "")))
		var group_row: Dictionary = group_rows.get(location.node_group_id, {})
		if not group_row.is_empty():
			var uses_min: int = int(group_row.get("uses_min", 0))
			var uses_max: int = int(group_row.get("uses_max", uses_min))
			location.remaining_uses = _next_group_uses(world_state, uses_min, uses_max)
		for raw_tag: Variant in entry["content_tags"]:
			location.content_tags.append(StringName(String(raw_tag)))
		# 6B.2：地点锚定到权威亚格坐标。优先用场景显式亚格；否则在该宏格 5×5 块内按确定顺序铺开。
		var cell: Variant = world_state.map_state.get_cell(location.cell_runtime_id)
		if cell != null:
			var base_x: int = cell.x * SGS.SUBGRID_PER_MACRO
			var base_y: int = cell.y * SGS.SUBGRID_PER_MACRO
			if entry.has("subgrid_x") and entry.has("subgrid_y"):
				var sx: int = int(entry["subgrid_x"])
				var sy: int = int(entry["subgrid_y"])
				if not SGS.is_valid_subgrid(sx, sy) or sx < base_x or sx > base_x + SGS.SUBGRID_PER_MACRO - 1 or sy < base_y or sy > base_y + SGS.SUBGRID_PER_MACRO - 1:
					errors.append("地点%s亚格坐标越出其所属宏格块。" % location.definition_id)
				else:
					location.subgrid_x = sx
					location.subgrid_y = sy
			else:
				var cnt: int = int(cell_location_count.get(location.cell_runtime_id, 0))
				cnt = mini(cnt, SGS.SUBGRID_PER_MACRO * SGS.SUBGRID_PER_MACRO - 1)
				location.subgrid_x = base_x + (cnt % SGS.SUBGRID_PER_MACRO)
				location.subgrid_y = base_y + (cnt / SGS.SUBGRID_PER_MACRO)
				cell_location_count[location.cell_runtime_id] = cnt + 1
		if not world_state.map_state.add_location(location):
			errors.append("地点运行状态加入失败：%s。" % location.definition_id)
		elif location.location_type == &"travel_anchor":
			if cell != null and cell.storage_location_runtime_id <= 0:
				cell.storage_location_runtime_id = location.runtime_id


func _next_group_uses(world_state: WorldState, uses_min: int, uses_max: int) -> int:
	if uses_max <= uses_min:
		return uses_min
	return world_state.random_streams.next_int_range(&"world_generation", uses_min, uses_max + 1)


func _build_routes(world_state: WorldState, entries: Array[Dictionary], runtime_ids: Dictionary, errors: Array[String]) -> void:
	for entry: Dictionary in entries:
		var route := ROUTE_STATE_SCRIPT.new()
		route.definition_id = StringName(entry["route_id"])
		route.runtime_id = int(runtime_ids[route.definition_id])
		route.from_location_runtime_id = _resolve(entry["from_location_id"], runtime_ids, "路线%s起点" % route.definition_id, errors)
		route.to_location_runtime_id = _resolve(entry["to_location_id"], runtime_ids, "路线%s终点" % route.definition_id, errors)
		route.distance = int(entry["distance_units"])
		route.is_bidirectional = bool(entry["bidirectional"])
		if not world_state.map_state.add_route(route):
			errors.append("路线运行状态加入失败：%s。" % route.definition_id)


func _build_characters(world_state: WorldState, entries: Array[Dictionary], runtime_ids: Dictionary, errors: Array[String]) -> void:
	for entry: Dictionary in entries:
		var character := CHARACTER_STATE_SCRIPT.new()
		character.definition_id = StringName(entry["character_id"])
		character.runtime_id = int(runtime_ids[character.definition_id])
		character.display_name = String(entry["display_name"])
		character.birth_year = int(entry["birth_year_offset"])
		character.birth_month = int(entry["birth_lunar_month"])
		character.birth_is_leap_month = bool(entry["birth_is_leap_month"])
		character.birth_day = int(entry["birth_lunar_day"])
		character.path_definition_id = StringName(entry["path_id"])
		character.realm_definition_id = StringName(entry["realm_id"])
		character.life_state = StringName(entry["life_state"])
		character.cell_runtime_id = _resolve(entry["cell_id"], runtime_ids, "人物%s所在格子" % character.definition_id, errors)
		character.location_runtime_id = _resolve(entry["location_id"], runtime_ids, "人物%s所在地点" % character.definition_id, errors)
		var char_loc: Variant = world_state.map_state.get_location(character.location_runtime_id)
		if char_loc != null:
			character.subgrid_x = char_loc.subgrid_x
			character.subgrid_y = char_loc.subgrid_y
		character.organization_runtime_id = _resolve_nullable(entry.get("organization_id"), runtime_ids, "人物%s所属宗门" % character.definition_id, errors)
		character.is_focus_character = bool(entry["is_focus_character"])
		character.cultivation_state.substage_index = int(entry.get("substage_index", 1))
		character.cultivation_state.progress_to_next_realm = _initial_progress_by_realm(character.realm_definition_id)
		character.cultivation_state.substage_index = _substage_for_progress(character.cultivation_state.progress_to_next_realm)
		character.cultivation_state.remaining_lifespan_sim_ticks = _initial_lifespan_ticks(character.realm_definition_id, character.birth_year)
		# P3-A：出生即自带「本境界知识库」。
		# 本作不设「凡人→胎息」突破，胎息是修行者的起点境界；若只在突破成功时授予，
		# 胎息单位将终身没有任何目录知识，窥探/认物/抢夺链在底层就断了。
		# 更高阶层的知识库仍由突破获得（见 cultivation_progression_service._grant_realm_catalog_knowledge）。
		if _realm_catalog_knowledge != null:
			_realm_catalog_knowledge.grant_for_realm(world_state, character, character.realm_definition_id, &"realm_catalog_innate")
		var profile: Dictionary = entry["decision_profile"]
		character.livelihood_state.basic_resource_units = int(profile.get("basic_resource_units", 3))
		character.cultivation_state.immortal_rice_units = int(profile.get("immortal_rice_units", RESOURCE_TARGET_BUFFER))
		# 经济闭环（最小运行闭环）：设定稀缺阈值缓冲，使消耗侧可自然驱动获取行为
		character.livelihood_state.target_resource_units = int(profile.get("target_resource_units", RESOURCE_TARGET_BUFFER))
		character.decision_state = CHARACTER_DECISION_STATE_SCRIPT.new()
		character.decision_state.personality.innate_base.set_from_dict(profile["personality_base"])
		character.decision_state.life_axis_definition_id = StringName(profile["life_axis_id"])
		character.decision_state.life_axis_started_sim_tick = world_state.absolute_sim_tick
		character.decision_state.next_life_review_year_index = int(profile["next_life_review_year_index"])
		character.decision_state.next_life_review_month_sequence = int(profile["next_life_review_month_sequence"])
		var initial_goal := LONG_TERM_GOAL_STATE_SCRIPT.new()
		initial_goal.runtime_id = world_state.allocate_runtime_id()
		initial_goal.goal_type_definition_id = StringName(profile["initial_goal_type_id"])
		initial_goal.source_kind = &"life_axis"
		initial_goal.axis_relationship = &"supports"
		initial_goal.status = &"primary_active"
		initial_goal.target_definition_id = character.path_definition_id
		initial_goal.created_sim_tick = world_state.absolute_sim_tick
		character.decision_state.long_term_goals.append(initial_goal)
		character.decision_state.primary_active_goal_runtime_id = initial_goal.runtime_id
		if not world_state.characters.add(character):
			errors.append("人物运行状态加入失败：%s。" % character.definition_id)
			continue
		var location: Variant = world_state.map_state.get_location(character.location_runtime_id)
		if location != null:
			location.character_runtime_ids.append(character.runtime_id)
		# 批次7：建局即按境界初始化战斗属性与技能槽（解锁内置技能 + 装配）
		if _combat_state != null:
			_combat_state.refresh_for_realm(character)


func _build_initial_items(world_state: WorldState, entries: Array[Dictionary], location_entries: Array[Dictionary], runtime_ids: Dictionary, catalog: ConfigCatalog, errors: Array[String]) -> void:
	var definitions: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"item_definitions"):
		definitions[StringName(row["item_id"])] = row
	for entry: Dictionary in entries:
		var item := ITEM_STATE_SCRIPT.new()
		item.runtime_id = int(runtime_ids[StringName(entry["item_instance_id"])])
		item.definition_id = StringName(entry["item_definition_id"])
		item.quantity = int(entry["quantity"])
		item.location_runtime_id = _resolve(entry["location_id"], runtime_ids, "初始物品%s所在地" % entry["item_instance_id"], errors)
		var definition: Dictionary = definitions.get(item.definition_id, {})
		item.is_stackable = bool(definition.get("is_stackable", false))
		item.max_stack = int(definition.get("max_stack", 1))
		item.container_capacity = int(definition.get("container_capacity", 0))
		for raw_chapter: String in String(definition.get("content_chapter_ids", "")).split("|", false):
			item.content_chapter_ids.append(StringName(raw_chapter))
		item.created_sim_tick = world_state.absolute_sim_tick
		if not world_state.items.add(item):
			errors.append("初始物品运行状态加入失败：%s。" % entry["item_instance_id"])
	_grant_initial_breakthrough_materials(world_state, catalog)
	_grant_batch2_book_instances(world_state, location_entries, runtime_ids, catalog, errors)


func _grant_batch2_book_instances(world_state: WorldState, location_entries: Array[Dictionary], runtime_ids: Dictionary, catalog: ConfigCatalog, errors: Array[String]) -> void:
	var book_definitions: Array[Dictionary] = []
	for row: Dictionary in catalog.get_csv_rows(&"item_definitions"):
		var item_id := String(row.get("item_id", ""))
		if item_id.begins_with("item_book_b2_") and String(row.get("item_category", "")) == "technique_manual":
			book_definitions.append(row)
	book_definitions.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return String(left.get("item_id", "")) < String(right.get("item_id", ""))
	)
	if book_definitions.size() != 124:
		errors.append("批次2B功法书定义必须恰好为124条，实际为%d条。" % book_definitions.size())
		return
	if location_entries.is_empty():
		errors.append("批次2B功法书建局至少需要一个地点。")
		return

	for index: int in range(book_definitions.size()):
		var definition: Dictionary = book_definitions[index]
		var item := ITEM_STATE_SCRIPT.new()
		item.runtime_id = world_state.allocate_runtime_id()
		item.definition_id = StringName(definition["item_id"])
		item.quantity = 1
		item.owner_character_runtime_id = 0
		item.claimant_kind = &"unowned"
		item.claimant_runtime_id = 0
		var location_entry: Dictionary = location_entries[index % location_entries.size()]
		item.location_runtime_id = _resolve(
			location_entry["location_id"],
			runtime_ids,
			"批次2B功法书%s所在地" % item.definition_id,
			errors,
		)
		item.is_stackable = bool(definition.get("is_stackable", false))
		item.max_stack = int(definition.get("max_stack", 1))
		item.container_capacity = int(definition.get("container_capacity", 0))
		for raw_chapter: String in String(definition.get("content_chapter_ids", "")).split("|", false):
			item.content_chapter_ids.append(StringName(raw_chapter))
		item.created_sim_tick = world_state.absolute_sim_tick
		if not world_state.items.add(item):
			errors.append("批次2B功法书运行状态加入失败：%s。" % item.definition_id)


func _grant_initial_breakthrough_materials(world_state: WorldState, catalog: ConfigCatalog) -> void:
	# 演化加速：按境界向人物发放突破材料与初始仙炁，打通"修为满→突破"的供应链
	var definitions: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"item_definitions"):
		definitions[StringName(row["item_id"])] = row
	var initial_qi := {
		&"realm_zifu": 1000,
		&"realm_foundation": 500,
		&"realm_qi_refining": 200,
		&"realm_fetal_breath": 50,
	}
	for character_runtime_id: int in world_state.characters.get_runtime_ids():
		var character: Variant = world_state.characters.get_character(character_runtime_id)
		if character == null:
			continue
		var rank: int = _realm_rank_of(character.realm_definition_id)
		character.cultivation_state.immortal_qi_units += int(initial_qi.get(character.realm_definition_id, 50))
		var grants: Array[Dictionary] = []
		if rank >= 3:  # 筑基及以上：小阶段丹 + 大阶段核
			grants.append({"definition_id": &"item_breakthrough_pill", "quantity": 2})
			grants.append({"definition_id": &"item_realm_core", "quantity": 1})
		elif rank == 2:  # 练气：小阶段丹 + 大阶段核（练气→筑基同样需要）
			grants.append({"definition_id": &"item_breakthrough_pill", "quantity": 1})
			grants.append({"definition_id": &"item_realm_core", "quantity": 1})
		for grant: Dictionary in grants:
			var item := ITEM_STATE_SCRIPT.new()
			item.runtime_id = world_state.allocate_runtime_id()
			item.definition_id = StringName(grant["definition_id"])
			item.quantity = int(grant["quantity"])
			item.owner_character_runtime_id = character.runtime_id
			item.claimant_kind = &"character"
			item.claimant_runtime_id = character.runtime_id
			var definition: Dictionary = definitions.get(item.definition_id, {})
			item.is_stackable = bool(definition.get("is_stackable", false))
			item.max_stack = int(definition.get("max_stack", 1))
			item.container_capacity = int(definition.get("container_capacity", 0))
			item.created_sim_tick = world_state.absolute_sim_tick
			world_state.items.add(item)
			# 持有者信息进入当地传播场：需要材料的人可借此知晓"谁持有"，形成追猎线索
			if grant["definition_id"] == &"item_realm_core" and world_state.rumor_fields != null:
				var field: Variant = world_state.rumor_fields.get_or_create_field(character.location_runtime_id)
				field.add_rumor(&"item_obtained", character.runtime_id, 0, item.runtime_id,
					world_state.absolute_sim_tick, &"important", "持有者持有突破核心")
	_grant_base_technique_manuals(world_state, catalog)


func _grant_base_technique_manuals(world_state: WorldState, catalog: ConfigCatalog) -> void:
	# 演化加速：向每位修行者发放本道途入门功法书（本人持有，随时可研读）
	var definitions: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"item_definitions"):
		definitions[StringName(row["item_id"])] = row
	var manual_by_path := {
		&"path_taixu_sword": &"item_foundation_manual_taixu",
		&"path_qingmu_vitality": &"item_manual_qingmu",
		&"path_xuanyue_body": &"item_manual_xuanyue",
		&"path_chixiao_fire": &"item_manual_chixiao",
		&"path_liuyun_talisman": &"item_manual_liuyun",
		&"path_hanyuan_water": &"item_manual_hanyuan",
	}
	for character_runtime_id: int in world_state.characters.get_runtime_ids():
		var character: Variant = world_state.characters.get_character(character_runtime_id)
		if character == null:
			continue
		var manual_id: StringName = manual_by_path.get(character.path_definition_id, &"")
		if manual_id.is_empty():
			continue
		var item := ITEM_STATE_SCRIPT.new()
		item.runtime_id = world_state.allocate_runtime_id()
		item.definition_id = manual_id
		item.quantity = 1
		item.owner_character_runtime_id = character.runtime_id
		item.claimant_kind = &"character"
		item.claimant_runtime_id = character.runtime_id
		var definition: Dictionary = definitions.get(item.definition_id, {})
		item.is_stackable = bool(definition.get("is_stackable", false))
		item.max_stack = int(definition.get("max_stack", 1))
		item.container_capacity = int(definition.get("container_capacity", 0))
		for raw_chapter: String in String(definition.get("content_chapter_ids", "")).split("|", false):
			item.content_chapter_ids.append(StringName(raw_chapter))
		item.created_sim_tick = world_state.absolute_sim_tick
		world_state.items.add(item)


func _realm_rank_of(realm_id: StringName) -> int:
	match String(realm_id):
		&"realm_zifu": return 4
		&"realm_foundation": return 3
		&"realm_qi_refining": return 2
		&"realm_fetal_breath": return 1
	return 0


func _build_organizations(world_state: WorldState, entries: Array[Dictionary], runtime_ids: Dictionary, authority_service: RefCounted, errors: Array[String]) -> void:
	for entry: Dictionary in entries:
		var organization := ORGANIZATION_STATE_SCRIPT.new()
		organization.definition_id = StringName(entry["organization_id"])
		organization.runtime_id = int(runtime_ids[organization.definition_id])
		organization.display_name = String(entry["display_name"])
		organization.manager_character_runtime_id = _resolve(entry["manager_character_id"], runtime_ids, "宗门%s管理者" % organization.definition_id, errors)
		organization.base_location_runtime_id = _resolve(entry["base_location_id"], runtime_ids, "宗门%s驻地" % organization.definition_id, errors)
		for raw_cell_id: Variant in entry["territory_cell_ids"]:
			organization.territory_cell_runtime_ids.append(_resolve(raw_cell_id, runtime_ids, "宗门%s领地" % organization.definition_id, errors))
		for raw_character_id: Variant in entry["member_character_ids"]:
			organization.member_character_runtime_ids.append(_resolve(raw_character_id, runtime_ids, "宗门%s成员" % organization.definition_id, errors))
		organization.resources = {
			"immortal_qi_units": int(entry.get("immortal_qi_units", 0)),
			"immortal_rice_units": int(entry.get("immortal_rice_units", FOUNDING_RESERVE_RICE)),
			"management_budget_units": int(entry["management_budget_units"]),
		}
		var appointment := ORGANIZATION_APPOINTMENT_SCRIPT.new()
		appointment.runtime_id = world_state.allocate_runtime_id()
		appointment.organization_runtime_id = organization.runtime_id
		appointment.position_definition_id = StringName(String(entry.get("manager_position_id", "")))
		appointment.holder_character_runtime_id = organization.manager_character_runtime_id
		appointment.started_sim_tick = world_state.absolute_sim_tick
		if not authority_service.has_definition(appointment.position_definition_id):
			errors.append("宗门%s引用未知管理职位：%s。" % [organization.definition_id, appointment.position_definition_id])
		organization.position_appointments.append(appointment)
		var initial_reports: Array[Dictionary] = []
		for raw_report: Variant in entry.get("initial_reports", []):
			if raw_report is Dictionary:
				initial_reports.append(raw_report)
		initial_reports.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return String(left.get("report_id", "")) < String(right.get("report_id", "")))
		for report_entry: Dictionary in initial_reports:
			var report := ORGANIZATION_REPORT_SCRIPT.new()
			report.runtime_id = world_state.allocate_runtime_id()
			report.definition_id = StringName(String(report_entry.get("report_id", "")))
			report.organization_runtime_id = organization.runtime_id
			report.domain_id = StringName(String(report_entry.get("domain_id", "")))
			report.reporter_character_runtime_id = _resolve(report_entry.get("reporter_character_id"), runtime_ids, "报告%s报告人" % report.definition_id, errors)
			report.recipient_appointment_runtime_id = appointment.runtime_id
			report.subject_kind = StringName(String(report_entry.get("subject_kind", "")))
			report.subject_runtime_id = _resolve(report_entry.get("subject_id"), runtime_ids, "报告%s主题" % report.definition_id, errors)
			report.fact_summary_code = StringName(String(report_entry.get("fact_summary_code", "")))
			report.created_sim_tick = int(report_entry.get("created_sim_tick", 0))
			report.sent_sim_tick = report.created_sim_tick
			report.delivered_sim_tick = int(report_entry.get("delivered_sim_tick", report.created_sim_tick))
			report.expires_sim_tick = int(report_entry.get("expires_sim_tick", 0))
			report.status = &"delivered"
			organization.reports.append(report)
		errors.append_array(authority_service.validate_organization_positions(organization))
		if not world_state.organizations.add(organization):
			errors.append("宗门运行状态加入失败：%s。" % organization.definition_id)


## 初始角色认知播种。2026-08-09（DEC-002 批D′-1）：改走共享的 CognitionSeedingService（默认 2 跳），
## 与新人入世（population_recruitment_service）和到访学习（job_scheduler）保持同一口径。
func _initialize_character_cognition(world_state: WorldState) -> void:
	for character_data: Dictionary in world_state.characters.to_canonical_array():
		var character: Variant = world_state.characters.get_character(int(character_data["runtime_id"]))
		if character.organization_runtime_id > 0:
			character.decision_state.cognition.add_known_organization(character.organization_runtime_id)
		var location: Variant = world_state.map_state.get_location(character.location_runtime_id)
		COGNITION_SEEDING.seed_surroundings(world_state, character, location)


func _initialize_m4_material_state(world_state: WorldState) -> void:
	for item_data: Dictionary in world_state.items.to_canonical_array():
		var item: Variant = world_state.items.get_item(int(item_data["runtime_id"]))
		if item.location_runtime_id <= 0:
			continue
		if String(item.definition_id).begins_with("item_book_b2_"):
			continue
		var location: Variant = world_state.map_state.get_location(item.location_runtime_id)
		var cell: Variant = null if location == null else world_state.map_state.get_cell(location.cell_runtime_id)
		if cell != null and cell.owner_organization_runtime_id > 0:
			item.claimant_kind = &"organization"
			item.claimant_runtime_id = cell.owner_organization_runtime_id


func _initial_progress_by_realm(realm_id: StringName) -> int:
	# 演化加速：建局按境界分配已有修为，形成境界梯度与突破起点
	match String(realm_id):
		&"realm_zifu": return 8000
		&"realm_foundation": return 6000
		&"realm_qi_refining": return 4000
		_: return 2000


func _substage_for_progress(progress: int) -> int:
	if progress >= 3000:
		return 3
	if progress >= 1500:
		return 2
	return 1


func _initial_lifespan_ticks(realm_id: StringName, birth_year_offset: int = 0) -> int:
	# 演化加速：寿元压缩（原 120/200/300/500 → 60/90/130/200 → 45/65/90/140 → 55/75/105/160 调参）
	var years := {
		&"realm_fetal_breath": 55,
		&"realm_qi_refining": 75,
		&"realm_foundation": 105,
		&"realm_zifu": 160,
	}
	var realm_lifespan_years: int = int(years.get(realm_id, 60))
	# 年龄扣减：出生越早的人物已消耗越多寿元，剩余寿元 = 境界寿元 - 已活年数
	var lived_years := maxi(0, -birth_year_offset)
	var remaining_years := maxi(5, realm_lifespan_years - lived_years)
	return remaining_years * 365 * 1440


func _validate_world(world_state: WorldState) -> Array[String]:
	var errors: Array[String] = []
	errors.append_array(world_state.map_state.validate_invariants())
	errors.append_array(world_state.characters.validate_references(world_state.map_state, world_state.organizations, world_state.items))
	errors.append_array(world_state.items.validate(world_state))
	errors.append_array(world_state.organizations.validate_references(world_state.map_state, world_state.characters, world_state.items, world_state.event_store))
	for cell_data: Dictionary in world_state.map_state.to_canonical_dict()["cells"]:
		var cell_owner := int(cell_data["owner_organization_runtime_id"])
		var indexed_owner: int = world_state.organizations.get_owner_runtime_id(int(cell_data["runtime_id"]))
		if cell_owner != indexed_owner:
			errors.append("格子%d的所属宗门与领地索引不一致。" % int(cell_data["runtime_id"]))
	return errors


func _resolve(raw_definition_id: Variant, runtime_ids: Dictionary, context: String, errors: Array[String]) -> int:
	var definition_id := StringName(String(raw_definition_id))
	if not runtime_ids.has(definition_id):
		errors.append("%s引用不存在：%s。" % [context, definition_id])
		return 0
	return int(runtime_ids[definition_id])


func _resolve_nullable(raw_definition_id: Variant, runtime_ids: Dictionary, context: String, errors: Array[String]) -> int:
	if raw_definition_id == null or String(raw_definition_id).is_empty():
		return 0
	return _resolve(raw_definition_id, runtime_ids, context, errors)


func _record_bootstrapped_event(world_state: WorldState) -> void:
	var event := DomainEvent.new()
	event.event_id = world_state.allocate_runtime_id()
	event.event_type = &"world_bootstrapped"
	event.world_tick = world_state.absolute_sim_tick
	event.result_code = &"scenario_ready"
	event.structured_payload = {
		"cell_count": world_state.map_state.get_cell_count(),
		"character_count": world_state.characters.get_count(),
		"location_count": world_state.map_state.get_location_count(),
		"organization_count": world_state.organizations.get_count(),
		"organization_position_count": world_state.organizations.get_appointment_count(),
		"organization_report_count": world_state.organizations.get_report_count(),
		"route_count": world_state.map_state.get_route_count(),
		"scenario_definition_id": String(world_state.scenario_definition_id),
	}
	event.order_key = StableOrderKey.new()
	event.order_key.due_sim_tick = world_state.absolute_sim_tick
	event.order_key.simulation_phase_priority = 0
	event.order_key.event_type_priority = 1
	event.order_key.source_runtime_id = 0
	event.order_key.creation_sequence = world_state.allocate_creation_sequence()
	world_state.event_store.append(event)
