extends RefCounted

const WORLD_BOOTSTRAP_SERVICE_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_default_scenario_bootstrap(failures)
	_test_order_independent_bootstrap(failures)
	_test_broken_reference_rejected(failures)
	return failures


func _test_default_scenario_bootstrap(failures: Array[String]) -> void:
	var catalog: Variant = _load_catalog(failures)
	if catalog == null:
		return
	var world := _new_initialized_world(catalog, 20260728)
	var errors: Array[String] = WORLD_BOOTSTRAP_SERVICE_SCRIPT.new().bootstrap(world, catalog)
	if not errors.is_empty():
		failures.append("默认场景建局应成功：%s" % " | ".join(errors))
		return
	_expect_equal(failures, world.scenario_definition_id, &"scenario_m1_default", "建局应记录场景定义ID。")
	_expect_equal(failures, world.map_state.get_cell_count(), 64, "建局应生成64个格子。")
	_expect_equal(failures, world.map_state.get_location_count(), 76, "建局应生成76个地点。")
	_expect_equal(failures, world.map_state.get_route_count(), 124, "建局应生成124条路线。")
	_expect_equal(failures, world.characters.get_count(), 40, "建局应生成40个人物。")
	_expect_equal(failures, world.organizations.get_count(), 4, "建局应生成4个宗门。")
	_expect_equal(failures, world.event_store.get_event_count(), 2, "成功建局应追加一个领域事件。")
	_expect_equal(failures, world.event_store.get_event(363).event_type, &"world_bootstrapped", "M4.4建局事件ID应稳定为363。")
	_expect_equal(failures, world.runtime_id_allocator.next_runtime_id, 364, "M4.4完整建局后的下一运行ID应稳定为364。")
	_expect_equal(failures, world.organizations.get_appointment_count(), 4, "M3.1建局应生成4条活动宗主任职。")
	_expect_equal(failures, world.organizations.get_report_count(), 4, "M3.1建局应生成4条初始职位报告。")
	_expect_equal(failures, world.items.to_canonical_array().size(), 5, "M4.4建局应生成一本飞地功法书与四枚阵基。")

	var shen: Variant = world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	var taiheng: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var gate: Variant = world.map_state.get_location_by_definition_id(&"location_taiheng_gate")
	if shen == null or taiheng == null or gate == null:
		failures.append("重点人物、太衡宗和天衡山门应可按定义ID查询。")
	else:
		_expect_equal(failures, shen.organization_runtime_id, taiheng.runtime_id, "人物宗门引用应转换为运行时ID。")
		_expect_equal(failures, taiheng.manager_character_runtime_id, shen.runtime_id, "宗门管理者引用应闭合。")
		_expect_equal(failures, shen.location_runtime_id, gate.runtime_id, "人物地点引用应闭合。")
		if not gate.character_runtime_ids.has(shen.runtime_id):
			failures.append("地点应建立人物反向索引。")


func _test_order_independent_bootstrap(failures: Array[String]) -> void:
	var catalog: Variant = _load_catalog(failures)
	if catalog == null:
		return
	var first := _new_initialized_world(catalog, 42)
	var first_errors: Array[String] = WORLD_BOOTSTRAP_SERVICE_SCRIPT.new().bootstrap(first, catalog)
	if not first_errors.is_empty():
		failures.append("排序独立性基准建局失败：%s" % " | ".join(first_errors))
		return
	var expected_hash := StateHashService.new().calculate(first, catalog)
	var scenario: Dictionary = catalog.get_json_document(&"m1_default_scenario")
	for category: String in ["cells", "locations", "routes", "characters", "organizations"]:
		var reversed: Array = scenario[category]
		reversed.reverse()
		scenario[category] = reversed
	catalog.store_json_document(&"m1_default_scenario", scenario)
	var second := _new_initialized_world(catalog, 42)
	var second_errors: Array[String] = WORLD_BOOTSTRAP_SERVICE_SCRIPT.new().bootstrap(second, catalog)
	if not second_errors.is_empty():
		failures.append("倒序场景建局失败：%s" % " | ".join(second_errors))
		return
	_expect_equal(failures, StateHashService.new().calculate(second, catalog), expected_hash, "场景数组输入顺序不得改变初始状态哈希。")
	var first_shen: Variant = first.characters.get_character_by_definition_id(&"character_shen_hengyue")
	var second_shen: Variant = second.characters.get_character_by_definition_id(&"character_shen_hengyue")
	_expect_equal(failures, second_shen.runtime_id, first_shen.runtime_id, "场景数组输入顺序不得改变人物运行ID。")


func _test_broken_reference_rejected(failures: Array[String]) -> void:
	var catalog: Variant = _load_catalog(failures)
	if catalog == null:
		return
	var scenario: Dictionary = catalog.get_json_document(&"m1_default_scenario")
	var characters: Array = scenario["characters"]
	var broken_character: Dictionary = characters[0]
	broken_character["location_id"] = "location_missing"
	characters[0] = broken_character
	scenario["characters"] = characters
	catalog.store_json_document(&"m1_default_scenario", scenario)
	var world := _new_initialized_world(catalog, 7)
	var errors: Array[String] = WORLD_BOOTSTRAP_SERVICE_SCRIPT.new().bootstrap(world, catalog)
	if errors.is_empty():
		failures.append("确定性建局必须拒绝断裂运行时引用。")
	if world.event_store.get_event_count() != 1:
		failures.append("失败建局不得产生world_bootstrapped事件。")


func _load_catalog(failures: Array[String]) -> Variant:
	var result := ConfigService.new().load_default_manifest()
	if not result.is_success():
		failures.append("建局测试加载默认配置失败：%s" % " | ".join(result.errors))
		return null
	return result.catalog


func _new_initialized_world(catalog: ConfigCatalog, seed: int) -> WorldState:
	var world := WorldState.new()
	world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	return world


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
