extends RefCounted

const MAP_STATE_SCRIPT := preload("res://src/sim/state/map/map_state.gd")
const MAP_CELL_STATE_SCRIPT := preload("res://src/sim/state/map/map_cell_state.gd")
const LOCATION_STATE_SCRIPT := preload("res://src/sim/state/map/location_state.gd")
const ROUTE_STATE_SCRIPT := preload("res://src/sim/state/map/route_state.gd")
const CHARACTER_STATE_SCRIPT := preload("res://src/sim/state/characters/character_state.gd")
const CHARACTER_COLLECTION_SCRIPT := preload("res://src/sim/state/characters/character_state_collection.gd")
const CHARACTER_DECISION_STATE_SCRIPT := preload("res://src/sim/state/characters/character_decision_state.gd")
const ORGANIZATION_STATE_SCRIPT := preload("res://src/sim/state/organizations/organization_state.gd")
const ORGANIZATION_COLLECTION_SCRIPT := preload("res://src/sim/state/organizations/organization_state_collection.gd")
const ORGANIZATION_APPOINTMENT_SCRIPT := preload("res://src/sim/state/organizations/organization_position_appointment_state.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_map_indexes_and_rejections(failures)
	_test_cross_domain_references(failures)
	_test_canonical_order(failures)
	_test_world_state_initialization(failures)
	return failures


func _test_map_indexes_and_rejections(failures: Array[String]) -> void:
	var map := MAP_STATE_SCRIPT.new()
	map.width = 2
	map.height = 1
	var first: Variant = _make_cell(2, &"cell_b", 1, 0)
	var second: Variant = _make_cell(1, &"cell_a", 0, 0)
	_expect_true(failures, map.add_cell(first), "合法格子应加入地图。")
	_expect_true(failures, map.add_cell(second), "第二个合法格子应加入地图。")
	_expect_true(failures, map.get_cell_by_coordinate(0, 0) == second, "坐标索引应返回对应格子。")
	_expect_false(failures, map.add_cell(_make_cell(2, &"cell_duplicate_runtime", 3, 0)), "地图必须拒绝重复运行时ID。")
	_expect_false(failures, map.add_cell(_make_cell(3, &"cell_duplicate_coordinate", 0, 0)), "地图必须拒绝重复坐标。")

	var left: Variant = _make_location(3, &"location_left", 1)
	var right: Variant = _make_location(4, &"location_right", 2)
	_expect_true(failures, map.add_location(left), "合法地点应加入地图。")
	_expect_true(failures, map.add_location(right), "第二个合法地点应加入地图。")
	_expect_false(failures, map.add_location(_make_location(5, &"location_broken", 999)), "地点不能引用不存在的格子。")
	var route: Variant = _make_route(5, &"route_main", 3, 4)
	_expect_true(failures, map.add_route(route), "合法路线应加入地图。")
	_expect_false(failures, map.add_route(_make_route(6, &"route_reverse", 4, 3)), "双向路线必须拒绝倒序重复端点。")
	_expect_equal(failures, left.route_runtime_ids, [5], "地点应建立路线反向索引。")


func _test_cross_domain_references(failures: Array[String]) -> void:
	var map := MAP_STATE_SCRIPT.new()
	map.add_cell(_make_cell(1, &"cell_a", 0, 0))
	map.add_location(_make_location(2, &"location_a", 1))
	var characters := CHARACTER_COLLECTION_SCRIPT.new()
	var organizations := ORGANIZATION_COLLECTION_SCRIPT.new()
	var character: Variant = _make_character(3, &"character_a", 1, 2, 4)
	_expect_true(failures, characters.add(character), "合法人物应加入集合。")
	var organization: Variant = _make_organization(4, &"organization_a", 2, 3, [1], [3])
	_expect_true(failures, organizations.add(organization), "合法宗门应加入集合。")
	_expect_equal(failures, characters.get_runtime_ids_at_location(2), [3], "人物地点索引应可重建查询。")
	_expect_equal(failures, characters.get_runtime_ids_in_organization(4), [3], "人物宗门索引应可重建查询。")
	_expect_equal(failures, organizations.get_owner_runtime_id(1), 4, "领地索引应返回宗门。")
	_expect_true(failures, characters.validate_references(map, organizations).is_empty(), "完整人物引用应通过校验。")
	_expect_true(failures, organizations.validate_references(map, characters).is_empty(), "完整宗门引用应通过校验。")

	var broken_characters := CHARACTER_COLLECTION_SCRIPT.new()
	broken_characters.add(_make_character(8, &"character_broken", 1, 999, 0))
	_expect_false(failures, broken_characters.validate_references(map, organizations).is_empty(), "断裂地点引用必须被发现。")
	var broken_organizations := ORGANIZATION_COLLECTION_SCRIPT.new()
	broken_organizations.add(_make_organization(9, &"organization_broken", 999, 998, [1], []))
	_expect_false(failures, broken_organizations.validate_references(map, characters).is_empty(), "断裂驻地和管理者引用必须被发现。")


func _test_canonical_order(failures: Array[String]) -> void:
	var first := MAP_STATE_SCRIPT.new()
	first.add_cell(_make_cell(2, &"cell_b", 1, 0))
	first.add_cell(_make_cell(1, &"cell_a", 0, 0))
	var second := MAP_STATE_SCRIPT.new()
	second.add_cell(_make_cell(1, &"cell_a", 0, 0))
	second.add_cell(_make_cell(2, &"cell_b", 1, 0))
	_expect_equal(
		failures,
		CanonicalJsonSerializer.serialize(first.to_canonical_dict()),
		CanonicalJsonSerializer.serialize(second.to_canonical_dict()),
		"运行状态规范文本不得受插入顺序影响。"
	)


func _test_world_state_initialization(failures: Array[String]) -> void:
	var world := WorldState.new()
	world.initialize(42)
	_expect_true(failures, world.map_state != null, "世界初始化必须创建地图状态。")
	_expect_true(failures, world.characters != null, "世界初始化必须创建人物集合。")
	_expect_true(failures, world.organizations != null, "世界初始化必须创建宗门集合。")
	_expect_true(failures, world.flow_state != null, "世界初始化必须创建流程状态。")


func _make_cell(runtime_id: int, definition_id: StringName, x: int, y: int) -> Variant:
	var cell := MAP_CELL_STATE_SCRIPT.new()
	cell.runtime_id = runtime_id
	cell.definition_id = definition_id
	cell.display_name = String(definition_id)
	cell.x = x
	cell.y = y
	return cell


func _make_location(runtime_id: int, definition_id: StringName, cell_runtime_id: int) -> Variant:
	var location := LOCATION_STATE_SCRIPT.new()
	location.runtime_id = runtime_id
	location.definition_id = definition_id
	location.display_name = String(definition_id)
	location.location_type = &"travel_anchor"
	location.cell_runtime_id = cell_runtime_id
	return location


func _make_route(runtime_id: int, definition_id: StringName, from_id: int, to_id: int) -> Variant:
	var route := ROUTE_STATE_SCRIPT.new()
	route.runtime_id = runtime_id
	route.definition_id = definition_id
	route.from_location_runtime_id = from_id
	route.to_location_runtime_id = to_id
	route.distance = 1000
	return route


func _make_character(runtime_id: int, definition_id: StringName, cell_id: int, location_id: int, organization_id: int) -> Variant:
	var character := CHARACTER_STATE_SCRIPT.new()
	character.runtime_id = runtime_id
	character.definition_id = definition_id
	character.display_name = String(definition_id)
	character.cell_runtime_id = cell_id
	character.location_runtime_id = location_id
	character.organization_runtime_id = organization_id
	character.path_definition_id = &"path_test"
	character.realm_definition_id = &"realm_test"
	character.decision_state = CHARACTER_DECISION_STATE_SCRIPT.new()
	character.decision_state.life_axis_definition_id = &"life_axis_test"
	return character


func _make_organization(runtime_id: int, definition_id: StringName, base_id: int, manager_id: int, territory: Array[int], members: Array[int]) -> Variant:
	var organization := ORGANIZATION_STATE_SCRIPT.new()
	organization.runtime_id = runtime_id
	organization.definition_id = definition_id
	organization.display_name = String(definition_id)
	organization.base_location_runtime_id = base_id
	organization.manager_character_runtime_id = manager_id
	organization.territory_cell_runtime_ids = territory
	organization.member_character_runtime_ids = members
	var appointment := ORGANIZATION_APPOINTMENT_SCRIPT.new()
	appointment.runtime_id = runtime_id + 100
	appointment.organization_runtime_id = runtime_id
	appointment.position_definition_id = &"position_sect_leader"
	appointment.holder_character_runtime_id = manager_id
	organization.position_appointments.append(appointment)
	return organization


func _expect_true(failures: Array[String], actual: bool, message: String) -> void:
	if not actual:
		failures.append(message)


func _expect_false(failures: Array[String], actual: bool, message: String) -> void:
	if actual:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
