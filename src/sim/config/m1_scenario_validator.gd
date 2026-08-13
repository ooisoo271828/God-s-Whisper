extends RefCounted

const ALLOWED_ABUNDANCE: Array[String] = ["poor", "normal", "rich"]
const ALLOWED_LOCATION_TYPES: Array[String] = [
	"travel_anchor", "organization_base", "ruin", "resource_site", "challenge_site", "tavern",
]
const PERSONALITY_DIMENSIONS: Array[String] = [
	"risk_taking", "ambition", "time_preference", "promise_keeping", "harm_attitude", "suspicion",
	"sociability",
]
const EXPECTED_ORGANIZATION_MEMBERS := {
	"organization_taiheng": 12,
	"organization_qinglan": 7,
	"organization_chixiao": 7,
	"organization_liuyun": 4,
}
const EXPECTED_TERRITORY_COUNTS := {
	"organization_taiheng": 5,
	"organization_qinglan": 3,
	"organization_chixiao": 3,
	"organization_liuyun": 1,
}
const EXPECTED_REALM_COUNTS := {
	"realm_fetal_breath": 20,
	"realm_qi_refining": 26,
	"realm_foundation": 10,
	"realm_zifu": 4,
}
const EXPECTED_PATH_COUNTS := {
	"path_taixu_sword": 14,
	"path_qingmu_vitality": 13,
	"path_xuanyue_body": 10,
	"path_chixiao_fire": 13,
	"path_liuyun_talisman": 5,
	"path_hanyuan_water": 5,
}


static func validate(document: Variant, catalog: ConfigCatalog) -> Array[String]:
	var errors: Array[String] = []
	if not document is Dictionary:
		errors.append("M1默认场景根节点必须是JSON对象。")
		return errors
	var root: Dictionary = document
	for key: String in ["scenario_schema_version", "scenario_id", "display_name", "map", "cells", "locations", "routes", "initial_items", "organizations", "characters"]:
		if not root.has(key):
			errors.append("M1默认场景缺少字段：%s。" % key)
	if not errors.is_empty():
		return errors
	if not _is_integer(root["scenario_schema_version"]) or int(root["scenario_schema_version"]) != 5:
		errors.append("M3决议预留扩展场景仅支持scenario_schema_version=5。")
	if String(root["scenario_id"]) != "scenario_m1_default":
		errors.append("M1默认场景scenario_id必须为scenario_m1_default。")
	if not root["map"] is Dictionary:
		errors.append("M1默认场景map必须是对象。")
		return errors
	var map: Dictionary = root["map"]
	if not _is_integer(map.get("width")) or not _is_integer(map.get("height")) or int(map.get("width", 0)) != 8 or int(map.get("height", 0)) != 8:
		errors.append("M1默认场景地图必须严格为8×8。")

	var cells := _require_array(root, "cells", 64, errors)
	var locations := _require_array(root, "locations", 120, errors)
	# 188 = E锚·尺② D 拓扑手术（2026-08-13）：酒馆64→32、锚点68→41、产出点提度≥2 后 routes 数。
	var routes := _require_array(root, "routes", 188, errors)
	var organizations := _require_array(root, "organizations", 4, errors)
	# 2026-08-12 C3 人口扩容：40 → 60（+20 散修初始驻酒馆，缓解人烟密度）。
	var characters := _require_array(root, "characters", 60, errors)
	# 2026-08-12 缺陷#5：initial_items 4 条（4 阵核；太虚基础功法书随建局无主书一并清除）
	var initial_items := _require_array(root, "initial_items", 4, errors)
	if not errors.is_empty():
		return errors

	var cell_ids: Dictionary = {}
	var cell_by_coordinate: Dictionary = {}
	var cell_owner: Dictionary = {}
	var abundance_counts := {"poor": 0, "normal": 0, "rich": 0}
	for index: int in range(cells.size()):
		var raw_cell: Variant = cells[index]
		if not raw_cell is Dictionary:
			errors.append("cells[%d]必须是对象。" % index)
			continue
		var cell: Dictionary = raw_cell
		var cell_id := _read_definition_id(cell, "cell_id", "cells[%d]" % index, cell_ids, errors)
		if not _is_integer(cell.get("x")) or not _is_integer(cell.get("y")):
			errors.append("cells[%d]坐标必须是整数。" % index)
			continue
		var x := int(cell["x"])
		var y := int(cell["y"])
		if x < 0 or x >= 8 or y < 0 or y >= 8:
			errors.append("cells[%d]坐标越界：%d,%d。" % [index, x, y])
		var coordinate_key := "%d,%d" % [x, y]
		if cell_by_coordinate.has(coordinate_key):
			errors.append("M1默认场景坐标重复：%s。" % coordinate_key)
		cell_by_coordinate[coordinate_key] = cell_id
		var abundance := String(cell.get("abundance_tier", ""))
		if not ALLOWED_ABUNDANCE.has(abundance):
			errors.append("cells[%d].abundance_tier非法：%s。" % [index, abundance])
		else:
			abundance_counts[abundance] += 1
		cell_owner[cell_id] = cell.get("owner_organization_id")
	if abundance_counts != {"poor": 32, "normal": 19, "rich": 13}:
		errors.append("M1默认场景丰度必须为poor=32、normal=19、rich=13。")

	var location_ids: Dictionary = {}
	var location_cell: Dictionary = {}
	var primary_location_counts: Dictionary = {}
	for index: int in range(locations.size()):
		var raw_location: Variant = locations[index]
		if not raw_location is Dictionary:
			errors.append("locations[%d]必须是对象。" % index)
			continue
		var location: Dictionary = raw_location
		var location_id := _read_definition_id(location, "location_id", "locations[%d]" % index, location_ids, errors)
		var location_cell_id := String(location.get("cell_id", ""))
		if not cell_ids.has(location_cell_id):
			errors.append("locations[%d]引用未知cell_id：%s。" % [index, location_cell_id])
		location_cell[location_id] = location_cell_id
		var location_type := String(location.get("location_type", ""))
		if not ALLOWED_LOCATION_TYPES.has(location_type):
			errors.append("locations[%d].location_type非法：%s。" % [index, location_type])
		if not location.get("is_primary") is bool:
			errors.append("locations[%d].is_primary必须是布尔值。" % index)
		elif bool(location["is_primary"]):
			primary_location_counts[location_cell_id] = int(primary_location_counts.get(location_cell_id, 0)) + 1
	for cell_id: String in cell_ids.keys():
		if int(primary_location_counts.get(cell_id, 0)) != 1:
			errors.append("每格必须恰有一个主要旅行锚点：%s。" % cell_id)

	var route_ids: Dictionary = {}
	var route_pairs: Dictionary = {}
	var adjacency: Dictionary = {}
	for location_id: String in location_ids.keys():
		adjacency[location_id] = [] as Array[String]
	for index: int in range(routes.size()):
		var raw_route: Variant = routes[index]
		if not raw_route is Dictionary:
			errors.append("routes[%d]必须是对象。" % index)
			continue
		var route: Dictionary = raw_route
		_read_definition_id(route, "route_id", "routes[%d]" % index, route_ids, errors)
		var from_id := String(route.get("from_location_id", ""))
		var to_id := String(route.get("to_location_id", ""))
		if from_id == to_id or not location_ids.has(from_id) or not location_ids.has(to_id):
			errors.append("routes[%d]端点无效：%s -> %s。" % [index, from_id, to_id])
			continue
		var pair := from_id + "\u001f" + to_id if from_id < to_id else to_id + "\u001f" + from_id
		if route_pairs.has(pair):
			errors.append("M1默认场景存在重复无向路线：%s。" % pair)
		route_pairs[pair] = true
		if not _is_integer(route.get("distance_units")) or int(route.get("distance_units", 0)) <= 0:
			errors.append("routes[%d].distance_units必须是正整数。" % index)
		if route.get("bidirectional") != true:
			errors.append("M1默认场景所有路线必须双向。")
		(adjacency[from_id] as Array[String]).append(to_id)
		(adjacency[to_id] as Array[String]).append(from_id)
	_validate_connected_graph(adjacency, errors)

	var item_instance_ids: Dictionary = {}
	for index: int in range(initial_items.size()):
		var raw_item: Variant = initial_items[index]
		if not raw_item is Dictionary:
			errors.append("initial_items[%d]必须是对象。" % index)
			continue
		var item: Dictionary = raw_item
		_read_definition_id(item, "item_instance_id", "initial_items[%d]" % index, item_instance_ids, errors)
		var item_definition_id := String(item.get("item_definition_id", ""))
		if not _catalog_has_definition(catalog, &"item_definitions", "item_id", item_definition_id):
			errors.append("initial_items[%d]引用未知物品定义：%s。" % [index, item_definition_id])
		if not location_ids.has(String(item.get("location_id", ""))):
			errors.append("initial_items[%d]引用未知地点。" % index)
		if not _is_integer(item.get("quantity")) or int(item.get("quantity", 0)) <= 0:
			errors.append("initial_items[%d].quantity必须是正整数。" % index)

	var organization_ids: Dictionary = {}
	var organization_members: Dictionary = {}
	var organization_managers: Dictionary = {}
	var organization_initial_reporters: Dictionary = {}
	var report_ids: Dictionary = {}
	var total_territory := 0
	for index: int in range(organizations.size()):
		var raw_organization: Variant = organizations[index]
		if not raw_organization is Dictionary:
			errors.append("organizations[%d]必须是对象。" % index)
			continue
		var organization: Dictionary = raw_organization
		var organization_id := _read_definition_id(organization, "organization_id", "organizations[%d]" % index, organization_ids, errors)
		var member_ids := _string_array(organization.get("member_character_ids"), "organizations[%d].member_character_ids" % index, errors)
		var territory_ids := _string_array(organization.get("territory_cell_ids"), "organizations[%d].territory_cell_ids" % index, errors)
		organization_members[organization_id] = member_ids
		organization_managers[organization_id] = String(organization.get("manager_character_id", ""))
		var manager_position_id := String(organization.get("manager_position_id", ""))
		if not _catalog_has_definition(catalog, &"organization_position_definitions", "position_id", manager_position_id):
			errors.append("%s引用未知管理职位：%s。" % [organization_id, manager_position_id])
		if not _is_integer(organization.get("management_budget_units")) or int(organization.get("management_budget_units", -1)) < 0:
			errors.append("%s的management_budget_units必须是非负整数。" % organization_id)
		# 2026-08-12 缺陷#5：太衡宗初始报告主题从被清除的太虚书改为宗门自身状态；每宗门恰 1 条下限不变。
		var initial_reports := _require_array(organization, "initial_reports", 1, errors)
		for report_index: int in range(initial_reports.size()):
			var raw_report: Variant = initial_reports[report_index]
			if not raw_report is Dictionary:
				errors.append("organizations[%d].initial_reports[%d]必须是对象。" % [index, report_index])
				continue
			var report: Dictionary = raw_report
			var report_id := _read_definition_id(report, "report_id", "organizations[%d].initial_reports[%d]" % [index, report_index], report_ids, errors)
			if String(report.get("domain_id", "")).is_empty() or not DefinitionIdValidator.is_valid(String(report.get("domain_id", ""))):
				errors.append("报告%s的domain_id非法。" % report_id)
			var subject_kind := String(report.get("subject_kind", ""))
			var subject_id := String(report.get("subject_id", ""))
			if subject_kind == "organization" and subject_id != organization_id:
				errors.append("报告%s引用了其他宗门主题。" % report_id)
			elif subject_kind == "item" and not item_instance_ids.has(subject_id):
				errors.append("报告%s引用未知初始物品主题。" % report_id)
			elif subject_kind != "organization" and subject_kind != "item":
				errors.append("报告%s的主题类型在当前场景中不受支持。" % report_id)
			if String(report.get("fact_summary_code", "")).is_empty() or not DefinitionIdValidator.is_valid(String(report.get("fact_summary_code", ""))):
				errors.append("报告%s的fact_summary_code非法。" % report_id)
			for tick_field: String in ["created_sim_tick", "delivered_sim_tick", "expires_sim_tick"]:
				if not _is_integer(report.get(tick_field)) or int(report.get(tick_field, -1)) < 0:
					errors.append("报告%s的%s必须是非负整数。" % [report_id, tick_field])
			if int(report.get("delivered_sim_tick", -1)) < int(report.get("created_sim_tick", 0)):
				errors.append("报告%s不能早于创建时刻送达。" % report_id)
			if int(report.get("expires_sim_tick", 0)) > 0 and int(report.get("expires_sim_tick", 0)) < int(report.get("delivered_sim_tick", 0)):
				errors.append("报告%s不能早于送达时刻过期。" % report_id)
			organization_initial_reporters[organization_id] = String(report.get("reporter_character_id", ""))
		if member_ids.size() != int(EXPECTED_ORGANIZATION_MEMBERS.get(organization_id, -1)):
			errors.append("%s成员数不符合默认场景基线。" % organization_id)
		if territory_ids.size() != int(EXPECTED_TERRITORY_COUNTS.get(organization_id, -1)):
			errors.append("%s领地数不符合默认场景基线。" % organization_id)
		total_territory += territory_ids.size()
		for territory_id: String in territory_ids:
			if not cell_ids.has(territory_id) or String(cell_owner.get(territory_id, "")) != organization_id:
				errors.append("%s领地引用与MapCell所有权不一致：%s。" % [organization_id, territory_id])
		var base_location_id := String(organization.get("base_location_id", ""))
		if not location_ids.has(base_location_id):
			errors.append("%s主基地不存在：%s。" % [organization_id, base_location_id])
	if total_territory != 12:
		errors.append("M1默认场景宗门领地总数必须为12。")
	for cell_id: String in cell_owner.keys():
		var owner: Variant = cell_owner[cell_id]
		if owner != null and not organization_ids.has(String(owner)):
			errors.append("MapCell引用未知宗门：%s。" % owner)

	var character_ids: Dictionary = {}
	var character_organization: Dictionary = {}
	var character_life_state: Dictionary = {}
	var realm_counts: Dictionary = {}
	var path_counts: Dictionary = {}
	var focus_count := 0
	var scatter_count := 0
	for index: int in range(characters.size()):
		var raw_character: Variant = characters[index]
		if not raw_character is Dictionary:
			errors.append("characters[%d]必须是对象。" % index)
			continue
		var character: Dictionary = raw_character
		var character_id := _read_definition_id(character, "character_id", "characters[%d]" % index, character_ids, errors)
		var path_id := String(character.get("path_id", ""))
		var realm_id := String(character.get("realm_id", ""))
		if not _catalog_has_definition(catalog, &"paths", "path_id", path_id):
			errors.append("characters[%d]引用未知道途：%s。" % [index, path_id])
		if not _catalog_has_definition(catalog, &"realms", "realm_id", realm_id):
			errors.append("characters[%d]引用未知境界：%s。" % [index, realm_id])
		path_counts[path_id] = int(path_counts.get(path_id, 0)) + 1
		realm_counts[realm_id] = int(realm_counts.get(realm_id, 0)) + 1
		var cell_id := String(character.get("cell_id", ""))
		var location_id := String(character.get("location_id", ""))
		if not cell_ids.has(cell_id) or String(location_cell.get(location_id, "")) != cell_id:
			errors.append("characters[%d]位置格与地点不一致。" % index)
		var organization_value: Variant = character.get("organization_id")
		if organization_value == null:
			scatter_count += 1
			character_organization[character_id] = ""
		elif not organization_ids.has(String(organization_value)):
			errors.append("characters[%d]引用未知宗门：%s。" % [index, organization_value])
		else:
			character_organization[character_id] = String(organization_value)
		if character.get("life_state") != "alive":
			errors.append("M1默认场景初始人物必须全部存活。")
		character_life_state[character_id] = String(character.get("life_state", ""))
		if character.get("is_focus_character") is bool and bool(character["is_focus_character"]):
			focus_count += 1
		elif not character.get("is_focus_character") is bool:
			errors.append("characters[%d].is_focus_character必须是布尔值。" % index)
		if not _is_integer(character.get("birth_year_offset")) or int(character.get("birth_year_offset", 0)) >= 0:
			errors.append("characters[%d].birth_year_offset必须是负整数。" % index)
		if not _is_integer(character.get("birth_lunar_month")) or int(character.get("birth_lunar_month", 0)) < 1 or int(character.get("birth_lunar_month", 0)) > 12:
			errors.append("characters[%d]出生月份非法。" % index)
		if not _is_integer(character.get("birth_lunar_day")) or int(character.get("birth_lunar_day", 0)) < 1 or int(character.get("birth_lunar_day", 0)) > 29:
			errors.append("characters[%d]出生日期非法。" % index)
		_validate_decision_profile(character.get("decision_profile"), index, catalog, errors)
	# 2026-08-12 C3 人口扩容：散修 10→30（+20 游散驻酒馆），重点人物 8 不变。
	if scatter_count != 30 or focus_count != 8:
		errors.append("M1默认场景必须有30名散修和8名重点人物。")
	if realm_counts != EXPECTED_REALM_COUNTS:
		errors.append("M1默认场景境界人数不符合基线。")
	if path_counts != EXPECTED_PATH_COUNTS:
		errors.append("M1默认场景道途人数不符合基线。")

	for organization_id: String in organization_ids.keys():
		var configured_members: Array[String] = organization_members.get(organization_id, [])
		var actual_members: Array[String] = []
		for character_id: String in character_organization.keys():
			if character_organization[character_id] == organization_id:
				actual_members.append(character_id)
		configured_members.sort()
		actual_members.sort()
		if configured_members != actual_members:
			errors.append("%s成员列表与人物所属关系不一致。" % organization_id)
		var manager_id := String(organization_managers.get(organization_id, ""))
		if not actual_members.has(manager_id) or character_life_state.get(manager_id) != "alive":
			errors.append("%s管理者必须存在、属于本宗门且存活。" % organization_id)
		# 2026-08-12 缺陷#5：太衡宗初始报告已删除，报告人校验仅在有报告时执行。
		var initial_reporter_id := String(organization_initial_reporters.get(organization_id, ""))
		if not initial_reporter_id.is_empty() and (not actual_members.has(initial_reporter_id) or character_life_state.get(initial_reporter_id) != "alive"):
			errors.append("%s初始报告人必须存在、属于本宗门且存活。" % organization_id)
	return errors


static func _validate_decision_profile(value: Variant, character_index: int, catalog: ConfigCatalog, errors: Array[String]) -> void:
	var context := "characters[%d].decision_profile" % character_index
	if not value is Dictionary:
		errors.append("%s必须是对象。" % context)
		return
	var profile: Dictionary = value
	var personality_value: Variant = profile.get("personality_base")
	if not personality_value is Dictionary:
		errors.append("%s.personality_base必须是对象。" % context)
	else:
		var personality: Dictionary = personality_value
		for dimension: String in PERSONALITY_DIMENSIONS:
			if not _is_integer(personality.get(dimension)):
				errors.append("%s.personality_base.%s必须是整数。" % [context, dimension])
				continue
			var dimension_value := int(personality[dimension])
			if dimension_value < 0 or dimension_value > 100:
				errors.append("%s.personality_base.%s必须在0—100之间。" % [context, dimension])
	var life_axis_id := String(profile.get("life_axis_id", ""))
	if not _catalog_has_definition(catalog, &"life_axes", "life_axis_id", life_axis_id):
		errors.append("%s引用未知人生主轴：%s。" % [context, life_axis_id])
	var goal_type_id := String(profile.get("initial_goal_type_id", ""))
	if not _catalog_has_definition(catalog, &"long_term_goal_types", "goal_type_id", goal_type_id):
		errors.append("%s引用未知长期目标类型：%s。" % [context, goal_type_id])
	if not _is_integer(profile.get("basic_resource_units", 3)) or int(profile.get("basic_resource_units", 3)) < 0:
		errors.append("%s.basic_resource_units必须是非负整数。" % context)
	if not _is_integer(profile.get("next_life_review_year_index")) or int(profile.get("next_life_review_year_index", 0)) < 1 or int(profile.get("next_life_review_year_index", 0)) > 10:
		errors.append("%s.next_life_review_year_index必须在1—10之间。" % context)
	if not _is_integer(profile.get("next_life_review_month_sequence")) or int(profile.get("next_life_review_month_sequence", 0)) < 1 or int(profile.get("next_life_review_month_sequence", 0)) > 12:
		errors.append("%s.next_life_review_month_sequence必须在1—12之间。" % context)


static func _require_array(root: Dictionary, key: String, expected_size: int, errors: Array[String]) -> Array:
	if not root[key] is Array:
		errors.append("M1默认场景%s必须是数组。" % key)
		return []
	var result: Array = root[key]
	if result.size() != expected_size:
		errors.append("M1默认场景%s数量必须为%d，实际为%d。" % [key, expected_size, result.size()])
	return result


static func _read_definition_id(value: Dictionary, key: String, context: String, seen: Dictionary, errors: Array[String]) -> String:
	var definition_id := String(value.get(key, ""))
	if not DefinitionIdValidator.is_valid(definition_id):
		errors.append("%s.%s必须是稳定定义ID。" % [context, key])
	elif seen.has(definition_id):
		errors.append("%s.%s重复：%s。" % [context, key, definition_id])
	seen[definition_id] = true
	return definition_id


static func _string_array(value: Variant, context: String, errors: Array[String]) -> Array[String]:
	var result: Array[String] = []
	if not value is Array:
		errors.append("%s必须是数组。" % context)
		return result
	for item: Variant in value:
		if not item is String:
			errors.append("%s只能包含字符串。" % context)
		else:
			result.append(item)
	return result


static func _validate_connected_graph(adjacency: Dictionary, errors: Array[String]) -> void:
	if adjacency.is_empty():
		return
	var first_id := String(adjacency.keys()[0])
	var pending: Array[String] = [first_id]
	var visited: Dictionary = {first_id: true}
	while not pending.is_empty():
		var current: String = pending.pop_front()
		for neighbor: String in adjacency[current]:
			if not visited.has(neighbor):
				visited[neighbor] = true
				pending.append(neighbor)
	if visited.size() != adjacency.size():
		errors.append("M1默认场景路线图必须全部连通。")


static func _catalog_has_definition(catalog: ConfigCatalog, file_id: StringName, id_column: String, definition_id: String) -> bool:
	for row: Dictionary in catalog.get_csv_rows(file_id):
		if String(row.get(id_column, "")) == definition_id:
			return true
	return false


static func _is_integer(value: Variant) -> bool:
	return value is int or (value is float and is_equal_approx(value, round(value)))
