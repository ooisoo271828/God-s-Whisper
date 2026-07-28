extends RefCounted


func run() -> Array[String]:
	var failures: Array[String] = []
	var service := ConfigService.new()
	var first_result := service.load_default_manifest()
	if not first_result.is_success():
		failures.append("默认数据清单应通过校验：%s" % " | ".join(first_result.errors))
		return failures

	var catalog := first_result.catalog
	_expect_equal(failures, catalog.manifest_schema_version, 1, "清单schema版本应为1。")
	_expect_equal(failures, catalog.data_version, "m0.1.0", "数据版本应为m0.1.0。")
	_expect_equal(failures, catalog.minimum_rules_version, "0.1.0", "数据最低规则版本应为0.1.0。")
	_expect_equal(failures, catalog.maximum_rules_version_exclusive, "0.2.0", "数据最高排除规则版本应为0.2.0。")
	_expect_equal(failures, catalog.calendar_profile_id, &"hko_1984_2043_jiazi_v1", "应使用已锁定的历法profile。")
	_expect_equal(failures, catalog.calendar_profile_version, 1, "历法profile版本应为1。")
	_expect_equal(failures, catalog.get_file_count(), 2, "默认清单应声明两张历法表。")
	_expect_equal(failures, catalog.get_csv_rows(&"calendar_years").size(), 60, "年表应有60行。")
	_expect_equal(failures, catalog.get_csv_rows(&"calendar_months").size(), 742, "月表应有742行。")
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
	return failures


func _errors_contain(errors: Array[String], expected_fragment: String) -> bool:
	for error: String in errors:
		if error.contains(expected_fragment):
			return true
	return false


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
