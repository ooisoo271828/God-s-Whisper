extends RefCounted

const M1_SCENARIO_VALIDATOR = preload("res://src/sim/config/m1_scenario_validator.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var service := ConfigService.new()
	var first_result := service.load_default_manifest()
	if not first_result.is_success():
		failures.append("默认数据清单应通过校验：%s" % " | ".join(first_result.errors))
		return failures

	var catalog := first_result.catalog
	_expect_equal(failures, catalog.manifest_schema_version, 1, "清单schema版本应为1。")
	_expect_equal(failures, catalog.data_version, "inc2.2b.0", "数据版本应为inc2.2b.0。")
	_expect_equal(failures, catalog.minimum_rules_version, "0.5.9", "数据最低规则版本应为0.5.9。")
	_expect_equal(failures, catalog.maximum_rules_version_exclusive, "0.6.0", "数据最高排除规则版本应为0.6.0。")
	_expect_equal(failures, catalog.calendar_profile_id, &"hko_1984_2043_jiazi_v1", "应使用已锁定的历法profile。")
	_expect_equal(failures, catalog.calendar_profile_version, 1, "历法profile版本应为1。")
	_expect_equal(failures, catalog.get_file_count(), 30, "默认清单应声明三十个配置文件。")
	_expect_equal(failures, catalog.get_csv_rows(&"calendar_years").size(), 60, "年表应有60行。")
	_expect_equal(failures, catalog.get_csv_rows(&"calendar_months").size(), 742, "月表应有742行。")
	_expect_equal(failures, catalog.get_csv_rows(&"realms").size(), 4, "境界表应有4行。")
	_expect_equal(failures, catalog.get_csv_rows(&"paths").size(), 6, "道途表应有6行。")
	_expect_equal(failures, catalog.get_csv_rows(&"life_axes").size(), 6, "人生主轴表应有6行。")
	_expect_equal(failures, catalog.get_csv_rows(&"long_term_goal_types").size(), 6, "长期目标类型表应有6行。")
	_expect_equal(failures, catalog.get_csv_rows(&"wilderness_challenges").size(), 6, "M2.6应加载六个野外挑战模板（群组模板化）。")
	_expect_equal(failures, catalog.get_csv_rows(&"item_definitions").size(), 182, "批次2B应加载182种物品定义。")
	_expect_equal(failures, catalog.get_csv_rows(&"cultivation_substages").size(), 3, "M4.1应加载三个修炼小阶段。")
	_expect_equal(failures, catalog.get_csv_rows(&"technique_definitions").size(), 130, "批次2B应加载130个功法定义。")
	_expect_equal(failures, catalog.get_csv_rows(&"technique_chapters").size(), 137, "批次2B应加载137个功法章节。")
	_expect_equal(failures, catalog.get_csv_rows(&"stage_book_pool_entries").size(), 120, "批次2B阶段书库应有120行。")
	_expect_equal(failures, catalog.get_csv_rows(&"minor_breakthrough_requirements").size(), 12, "批次2B小突破需求应有12行。")
	_expect_equal(failures, catalog.get_csv_rows(&"major_breakthrough_recipe_entries").size(), 42, "批次2B大突破配方应有42行。")
	for file_id: StringName in [&"stage_book_pool_entries", &"minor_breakthrough_requirements", &"major_breakthrough_recipe_entries"]:
		if not catalog.has_file(file_id) or not FileAccess.file_exists(catalog.get_file_path(file_id)):
			failures.append("批次2B目录文件必须存在：%s" % file_id)
	_expect_equal(failures, catalog.get_csv_rows(&"territory_production").size(), 3, "M4.2应加载三档领地产出。")
	_expect_equal(failures, catalog.get_csv_rows(&"organization_affair_domains").size(), 6, "M3.2应加载六个宗门事务领域。")
	_expect_equal(failures, catalog.get_csv_rows(&"organization_decision_definitions").size(), 1, "M3.3应加载首个宗门决议定义。")
	_expect_equal(failures, catalog.get_csv_rows(&"organization_task_templates").size(), 1, "M3.4应加载首个统一宗门任务模板。")
	var scenario: Variant = catalog.get_json_document(&"m1_default_scenario")
	if not scenario is Dictionary:
		failures.append("默认M1场景应通过专用校验并进入配置目录。")
	else:
		_expect_equal(failures, scenario.get("cells", []).size(), 64, "默认M1场景应有64格。")
		_expect_equal(failures, scenario.get("locations", []).size(), 179, "默认M1场景应有179个地点（含 P3-B 新增 64 酒馆）。")
		_expect_equal(failures, scenario.get("routes", []).size(), 235, "默认M1场景应有235条路线（含 P3-B 新增酒馆连线）。")
		_expect_equal(failures, scenario.get("organizations", []).size(), 4, "默认M1场景应有4个宗门。")
		_expect_equal(failures, scenario.get("characters", []).size(), 40, "默认M1场景应有40个人物。")
		_expect_equal(failures, scenario.get("initial_items", []).size(), 5, "M4.4默认场景应有一本功法书和四枚宗门阵基。")
		var broken_scenario: Dictionary = scenario.duplicate(true)
		broken_scenario["cells"].pop_back()
		var scenario_errors: Array[String] = M1_SCENARIO_VALIDATOR.validate(broken_scenario, catalog)
		if not _errors_contain(scenario_errors, "cells数量必须为64"):
			failures.append("M1场景专用校验器必须拒绝缺格场景。")
	_expect_equal(failures, catalog.manifest_hash.length(), 64, "清单哈希应为64位SHA-256。")
	_expect_equal(
		failures,
		catalog.manifest_hash,
		FileAccess.get_sha256("res://data/data_manifest.json").to_lower(),
		"清单哈希应与文件字节一致。"
	)

	var first_month_rows := catalog.get_csv_rows(&"calendar_months")
	if first_month_rows.is_empty():
		failures.append("历法月表不得为空。")
	else:
		if not first_month_rows[0]["year_index"] is int:
			failures.append("CSV int字段应转换成强类型整数。")
		if not first_month_rows[0]["is_leap"] is bool:
			failures.append("CSV bool字段应转换成布尔值。")

	var second_result := service.load_default_manifest()
	if not second_result.is_success():
		failures.append("重复加载默认清单应成功。")
	else:
		_expect_equal(failures, second_result.catalog.manifest_hash, catalog.manifest_hash, "同一清单的哈希必须稳定。")

	var json_result := service.load_manifest("res://tests/fixtures/config_manifest_valid_json.json")
	if not json_result.is_success():
		failures.append("JSON配置应能通过统一清单加载：%s" % " | ".join(json_result.errors))
	else:
		var document: Variant = json_result.catalog.get_json_document(&"json_document")
		if not document is Dictionary or document.get("fixture_id", "") != "json_loader_smoke_test":
			failures.append("JSON配置内容应可从配置目录读取。")

	var bad_hash_result := service.load_manifest("res://tests/fixtures/config_manifest_bad_hash.json")
	if bad_hash_result.is_success() or not _errors_contain(bad_hash_result.errors, "哈希不匹配"):
		failures.append("文件SHA-256与清单不一致时必须明确失败。")

	var duplicate_result := service.load_manifest("res://tests/fixtures/config_manifest_duplicate_primary_key.json")
	if duplicate_result.is_success() or not _errors_contain(duplicate_result.errors, "主键重复"):
		failures.append("CSV重复主键必须明确失败。")

	var invalid_reference_result := service.load_manifest("res://tests/fixtures/config_manifest_invalid_reference.json")
	if invalid_reference_result.is_success() or not _errors_contain(invalid_reference_result.errors, "非法引用"):
		failures.append("CSV引用不存在的目标ID时必须明确失败。")

	var enum_nullable_result := service.load_manifest("res://tests/fixtures/config_manifest_enum_nullable.json")
	if not enum_nullable_result.is_success():
		failures.append("枚举字段和可空外键应通过校验：%s" % " | ".join(enum_nullable_result.errors))
	else:
		var nullable_rows := enum_nullable_result.catalog.get_csv_rows(&"enum_nullable_sources")
		if nullable_rows.size() != 2 or nullable_rows[1].get("target_id", &"none") != &"":
			failures.append("可空definition_id应加载为空StringName。")

	var enum_invalid_result := service.load_manifest("res://tests/fixtures/config_manifest_enum_invalid.json")
	if enum_invalid_result.is_success() or not _errors_contain(enum_invalid_result.errors, "不在允许值范围内"):
		failures.append("CSV枚举值超出allowed_values时必须明确失败。")
	return failures


func _errors_contain(errors: Array[String], expected_fragment: String) -> bool:
	for error: String in errors:
		if error.contains(expected_fragment):
			return true
	return false


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
