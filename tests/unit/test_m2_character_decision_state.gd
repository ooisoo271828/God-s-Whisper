extends RefCounted

const WORLD_BOOTSTRAP_SERVICE_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		return ["M2人物决策状态测试加载配置失败：%s" % " | ".join(config_result.errors)]
	var catalog: ConfigCatalog = config_result.catalog
	var world := WorldState.new()
	world.initialize(271828, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = WORLD_BOOTSTRAP_SERVICE_SCRIPT.new().bootstrap(world, catalog)
	if not errors.is_empty():
		return ["M2人物决策状态测试建局失败：%s" % " | ".join(errors)]
	var axis_ids := _definition_ids(catalog, &"life_axes", "life_axis_id")
	var goal_type_ids := _definition_ids(catalog, &"long_term_goal_types", "goal_type_id")
	var used_axes: Dictionary = {}
	var review_dates: Dictionary = {}
	var goal_runtime_ids: Dictionary = {}
	for character_data: Dictionary in world.characters.to_canonical_array():
		var character_id := int(character_data["runtime_id"])
		var decision: Dictionary = character_data["decision_state"]
		var context := "人物%d" % character_id
		var personality: Dictionary = decision["personality"]
		_assert_personality_layers(failures, personality, context)
		var axis_id := StringName(decision["life_axis_definition_id"])
		if not axis_ids.has(axis_id):
			failures.append("%s人生主轴引用未知定义：%s。" % [context, axis_id])
		used_axes[axis_id] = true
		var review_key := "%d:%d" % [decision["next_life_review_year_index"], decision["next_life_review_month_sequence"]]
		review_dates[review_key] = true
		var goals: Array = decision["long_term_goals"]
		_expect_equal(failures, goals.size(), 1, "%s开局应只有一个长期目标。" % context)
		if not goals.is_empty():
			var goal: Dictionary = goals[0]
			var goal_runtime_id := int(goal["runtime_id"])
			if goal_runtime_ids.has(goal_runtime_id):
				failures.append("初始长期目标运行ID不得重复：%d。" % goal_runtime_id)
			goal_runtime_ids[goal_runtime_id] = true
			if not goal_type_ids.has(StringName(goal["goal_type_definition_id"])):
				failures.append("%s长期目标引用未知类型。" % context)
			_expect_equal(failures, goal["status"], "primary_active", "%s初始目标应为主要活跃。" % context)
			_expect_equal(failures, decision["primary_active_goal_runtime_id"], goal_runtime_id, "%s主要目标引用应闭合。" % context)
		_expect_equal(failures, decision["relationships"].size(), 0, "%s不应凭空生成主观关系。" % context)
		var cognition: Dictionary = decision["cognition"]
		if not cognition["known_character_runtime_ids"].has(character_id):
			failures.append("%s必须认识自己。" % context)
		if not cognition["known_cell_runtime_ids"].has(int(character_data["cell_runtime_id"])):
			failures.append("%s必须知道自己所在格。" % context)
		if not cognition["known_location_runtime_ids"].has(int(character_data["location_runtime_id"])):
			failures.append("%s必须知道自己所在地点。" % context)
		_assert_strictly_sorted(failures, cognition["known_character_runtime_ids"], "%s已知人物" % context)
		_assert_strictly_sorted(failures, cognition["known_location_runtime_ids"], "%s已知地点" % context)
		_assert_strictly_sorted(failures, cognition["known_route_runtime_ids"], "%s已知路线" % context)
	_expect_equal(failures, goal_runtime_ids.size(), 40, "40人应各有一个稳定目标运行ID。")
	if used_axes.size() < 4:
		failures.append("默认场景至少应展示4种不同人生主轴。")
	if review_dates.size() < 20:
		failures.append("40人的首次人生审视日期应充分错开。")
	_expect_equal(failures, StateHashService.STATE_HASH_SCHEMA_VERSION, "state-hash-v9", "任务承诺、评价和双账目必须进入M3.6的v9哈希。")
	return failures


func _assert_personality_layers(failures: Array[String], personality: Dictionary, context: String) -> void:
	var innate: Dictionary = personality["innate_base"]
	var persistent: Dictionary = personality["persistent_shaping"]
	var external: Dictionary = personality["external_influence"]
	for key: String in ["risk_taking", "ambition", "time_preference", "promise_keeping", "harm_attitude", "suspicion"]:
		var innate_value := int(innate[key])
		if innate_value < 0 or innate_value > 100:
			failures.append("%s先天人格%s超出0—100。" % [context, key])
		_expect_equal(failures, persistent[key], 0, "%s后天人格塑形应从0开始。" % context)
		_expect_equal(failures, external[key], 0, "%s外部人格影响应从0开始。" % context)


func _definition_ids(catalog: ConfigCatalog, file_id: StringName, id_field: String) -> Dictionary:
	var result: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(file_id):
		result[StringName(row[id_field])] = true
	return result


func _assert_strictly_sorted(failures: Array[String], values: Array, context: String) -> void:
	for index: int in range(1, values.size()):
		if int(values[index]) <= int(values[index - 1]):
			failures.append("%s必须稳定升序且不重复。" % context)
			return


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
