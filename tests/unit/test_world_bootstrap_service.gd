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
	_expect_equal(failures, world.map_state.get_location_count(), 179, "建局应生成179个地点（含 P3-B 新增 64 酒馆）。")
	_expect_equal(failures, world.map_state.get_route_count(), 235, "建局应生成235条路线（含 P3-B 新增酒馆连线）。")
	_expect_equal(failures, world.characters.get_count(), 40, "建局应生成40个人物。")
	_expect_equal(failures, world.organizations.get_count(), 4, "建局应生成4个宗门。")
	_expect_equal(failures, world.event_store.get_event_count(), 2, "成功建局应追加一个领域事件。")
	_expect_equal(failures, world.event_store.get_event(793).event_type, &"world_bootstrapped", "批次6建局事件ID应稳定为793（P3-B 导致整体位移 +136；此前 get_event(657) 在仅 2 事件世界上返回 Nil 触发潜伏 SCRIPT ERROR，且掩盖了下一行 next_runtime_id 断言）。")
	_expect_equal(failures, world.runtime_id_allocator.next_runtime_id, 794, "批次6完整建局后的下一运行ID应稳定为794（P3-B 位移 +136）。")
	_expect_equal(failures, world.organizations.get_appointment_count(), 4, "M3.1建局应生成4条活动宗主任职。")
	_expect_equal(failures, world.organizations.get_report_count(), 4, "M3.1建局应生成4条初始职位报告。")
	_expect_equal(failures, world.items.to_canonical_array().size(), 221, "批次2B建局应生成全部物品实例。")
	_expect_batch2_book_instances(failures, world, catalog)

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


func _expect_batch2_book_instances(failures: Array[String], world: WorldState, catalog: ConfigCatalog) -> void:
	var expected_rows: Array[Dictionary] = []
	for row: Dictionary in catalog.get_csv_rows(&"item_definitions"):
		var item_id := String(row.get("item_id", ""))
		if item_id.begins_with("item_book_b2_") and String(row.get("item_category", "")) == "technique_manual":
			expected_rows.append(row)
	expected_rows.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return String(left.get("item_id", "")) < String(right.get("item_id", ""))
	)

	var expected_definitions: Dictionary = {}
	for row: Dictionary in expected_rows:
		expected_definitions[String(row["item_id"])] = row
	var sorted_locations: Array[Dictionary] = []
	for raw_location: Dictionary in world.map_state.to_canonical_dict()["locations"]:
		sorted_locations.append(raw_location)
	sorted_locations.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return String(left["definition_id"]) < String(right["definition_id"])
	)

	var items_by_definition: Dictionary = {}
	var invalid_samples: Array[String] = []
	for item: Dictionary in world.items.to_canonical_array():
		var definition_id := String(item["definition_id"])
		if not definition_id.begins_with("item_book_b2_"):
			continue
		var invalid := items_by_definition.has(definition_id) or not expected_definitions.has(definition_id)
		items_by_definition[definition_id] = item
		if expected_definitions.has(definition_id):
			var definition: Dictionary = expected_definitions[definition_id]
			invalid = invalid or int(item["quantity"]) != 1
			invalid = invalid or int(item["owner_character_runtime_id"]) != 0
			invalid = invalid or int(item["location_runtime_id"]) <= 0 or world.map_state.get_location(int(item["location_runtime_id"])) == null
			invalid = invalid or String(item["claimant_kind"]) != "unowned" or int(item["claimant_runtime_id"]) != 0
			invalid = invalid or bool(item["is_stackable"]) != bool(definition.get("is_stackable", false))
			invalid = invalid or int(item["max_stack"]) != int(definition.get("max_stack", 1))
			invalid = invalid or int(item["container_capacity"]) != int(definition.get("container_capacity", 0))
			var expected_chapters: Array[String] = []
			for raw_chapter: String in String(definition.get("content_chapter_ids", "")).split("|", false):
				expected_chapters.append(raw_chapter)
			expected_chapters.sort()
			invalid = invalid or item["content_chapter_ids"] != expected_chapters or expected_chapters.is_empty()
		if invalid and invalid_samples.size() < 3:
			invalid_samples.append(definition_id)

	_expect_equal(failures, expected_rows.size(), 124, "批次2B目录应包含124本新书定义。")
	_expect_equal(failures, items_by_definition.size(), 124, "批次2B书籍定义必须各生成唯一实例。")
	if not invalid_samples.is_empty():
		failures.append("批次2B书籍实例契约失败，样例：%s" % ", ".join(invalid_samples))

	var location_failures: Array[String] = []
	for index: int in range(expected_rows.size()):
		var expected_id := String(expected_rows[index]["item_id"])
		if not items_by_definition.has(expected_id) or sorted_locations.is_empty():
			location_failures.append(expected_id)
			continue
		var expected_location_id := int(sorted_locations[index % sorted_locations.size()]["runtime_id"])
		if int(items_by_definition[expected_id]["location_runtime_id"]) != expected_location_id:
			location_failures.append(expected_id)
	if not location_failures.is_empty():
		failures.append("批次2B书籍地点轮转不稳定，样例：%s" % ", ".join(location_failures.slice(0, 3)))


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
	var first_gate: Variant = first.map_state.get_location_by_definition_id(&"location_taiheng_gate")
	var second_gate: Variant = second.map_state.get_location_by_definition_id(&"location_taiheng_gate")
	var first_taiheng: Variant = first.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var second_taiheng: Variant = second.organizations.get_organization_by_definition_id(&"organization_taiheng")
	_expect_equal(failures, second_gate.runtime_id, first_gate.runtime_id, "场景数组输入顺序不得改变地点运行ID。")
	_expect_equal(failures, second_taiheng.runtime_id, first_taiheng.runtime_id, "场景数组输入顺序不得改变宗门运行ID。")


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
