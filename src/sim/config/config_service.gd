class_name ConfigService
extends RefCounted

const DEFAULT_SCENARIO_VALIDATOR = preload("res://src/sim/config/m1_scenario_validator.gd")
const DEFAULT_MANIFEST_PATH: String = "res://data/data_manifest.json"
const CURRENT_RULES_VERSION: String = "0.5.11"
const ROOT_REQUIRED_KEYS: Array[String] = [
	"manifest_schema_version", "data_version", "minimum_rules_version",
	"maximum_rules_version_exclusive", "calendar_profile", "files",
]
const FILE_REQUIRED_KEYS: Array[String] = [
	"id", "path", "format", "schema_version", "load_order", "sha256",
]
const FILE_OPTIONAL_KEYS: Array[String] = [
	"columns", "primary_key", "references", "root_type", "validator_id",
]
const COLUMN_REQUIRED_KEYS: Array[String] = ["name", "type"]
const COLUMN_OPTIONAL_KEYS: Array[String] = ["min", "max", "allow_empty", "allowed_values"]
const REFERENCE_REQUIRED_KEYS: Array[String] = [
	"source_columns", "target_file_id", "target_columns",
]
const REFERENCE_OPTIONAL_KEYS: Array[String] = ["allow_empty"]


func load_default_manifest() -> ConfigLoadResult:
	return load_manifest(DEFAULT_MANIFEST_PATH)


func load_manifest(manifest_path: String) -> ConfigLoadResult:
	var result := ConfigLoadResult.new()
	var errors := result.errors
	var manifest_text := _read_text_file(manifest_path, errors)
	if not errors.is_empty():
		return result

	var parser := JSON.new()
	var parse_error := parser.parse(manifest_text)
	if parse_error != OK:
		errors.append("数据清单JSON解析失败，第%d行：%s" % [parser.get_error_line(), parser.get_error_message()])
		return result
	if not parser.data is Dictionary:
		errors.append("数据清单根节点必须是JSON对象。")
		return result

	var root: Dictionary = parser.data
	_validate_keys(root, ROOT_REQUIRED_KEYS, [], "data_manifest", errors)
	if not errors.is_empty():
		return result

	var catalog := ConfigCatalog.new()
	_read_root_metadata(root, catalog, errors)
	_read_file_definitions(root["files"], catalog, errors)
	if not errors.is_empty():
		return result

	catalog.manifest_hash = FileAccess.get_sha256(manifest_path).to_lower()
	_load_declared_files(catalog, errors)
	if errors.is_empty():
		_validate_references(catalog, errors)
	if errors.is_empty():
		result.catalog = catalog
	return result


func _read_root_metadata(root: Dictionary, catalog: ConfigCatalog, errors: Array[String]) -> void:
	if not _is_json_integer(root["manifest_schema_version"]):
		errors.append("manifest_schema_version必须是整数。")
	elif int(root["manifest_schema_version"]) != 1:
		errors.append("当前仅支持manifest_schema_version=1。")
	else:
		catalog.manifest_schema_version = int(root["manifest_schema_version"])

	if not root["data_version"] is String or String(root["data_version"]).is_empty():
		errors.append("data_version必须是非空字符串。")
	else:
		catalog.data_version = root["data_version"]
	if not root["minimum_rules_version"] is String or String(root["minimum_rules_version"]).is_empty():
		errors.append("minimum_rules_version必须是非空字符串。")
	else:
		catalog.minimum_rules_version = root["minimum_rules_version"]
	if not root["maximum_rules_version_exclusive"] is String or String(root["maximum_rules_version_exclusive"]).is_empty():
		errors.append("maximum_rules_version_exclusive必须是非空字符串。")
	else:
		catalog.maximum_rules_version_exclusive = root["maximum_rules_version_exclusive"]
	_validate_rules_compatibility(catalog, errors)

	if not root["calendar_profile"] is Dictionary:
		errors.append("calendar_profile必须是JSON对象。")
		return
	var profile: Dictionary = root["calendar_profile"]
	_validate_keys(profile, ["id", "version"], [], "calendar_profile", errors)
	if not profile.has("id") or not profile["id"] is String or String(profile["id"]).is_empty():
		errors.append("calendar_profile.id必须是非空字符串。")
	else:
		catalog.calendar_profile_id = StringName(profile["id"])
		if not DefinitionIdValidator.is_valid(String(profile["id"])):
			errors.append("calendar_profile.id必须是稳定小写定义ID。")
	if not profile.has("version") or not _is_json_integer(profile["version"]):
		errors.append("calendar_profile.version必须是整数。")
	else:
		catalog.calendar_profile_version = int(profile["version"])


func _read_file_definitions(raw_files: Variant, catalog: ConfigCatalog, errors: Array[String]) -> void:
	if not raw_files is Array:
		errors.append("files必须是JSON数组。")
		return
	var seen_paths: Dictionary = {}
	var seen_load_orders: Dictionary = {}
	for file_index: int in range(raw_files.size()):
		var raw_file: Variant = raw_files[file_index]
		var context := "files[%d]" % file_index
		if not raw_file is Dictionary:
			errors.append("%s必须是JSON对象。" % context)
			continue
		var file_object: Dictionary = raw_file
		_validate_keys(file_object, FILE_REQUIRED_KEYS, FILE_OPTIONAL_KEYS, context, errors)
		if not _has_required_keys(file_object, FILE_REQUIRED_KEYS):
			continue

		var definition := ConfigFileDefinition.new()
		definition.id = StringName(String(file_object["id"]))
		definition.path = String(file_object["path"])
		definition.format = StringName(String(file_object["format"]).to_lower())
		definition.sha256 = String(file_object["sha256"]).to_lower()
		if definition.id == &"" or definition.path.is_empty():
			errors.append("%s的id和path不得为空。" % context)
		elif not DefinitionIdValidator.is_valid(String(definition.id)):
			errors.append("%s.id必须是稳定小写定义ID。" % context)
		if catalog.has_file(definition.id):
			errors.append("配置文件id重复：%s。" % definition.id)
		if seen_paths.has(definition.path):
			errors.append("配置文件path重复：%s。" % definition.path)
		seen_paths[definition.path] = true
		if definition.format != &"csv" and definition.format != &"json":
			errors.append("%s的format必须为csv或json。" % context)
		if not _is_json_integer(file_object["schema_version"]) or int(file_object["schema_version"]) < 1:
			errors.append("%s.schema_version必须是正整数。" % context)
		else:
			definition.schema_version = int(file_object["schema_version"])
		if not _is_json_integer(file_object["load_order"]):
			errors.append("%s.load_order必须是整数。" % context)
		else:
			definition.load_order = int(file_object["load_order"])
			if seen_load_orders.has(definition.load_order):
				errors.append("配置文件load_order重复：%d。" % definition.load_order)
			seen_load_orders[definition.load_order] = true
		if definition.sha256.length() != 64 or not definition.sha256.is_valid_hex_number(false):
			errors.append("%s.sha256必须是64位十六进制字符串。" % context)

		if definition.format == &"csv":
			_read_csv_schema(file_object, definition, context, errors)
		else:
			_read_json_schema(file_object, definition, context, errors)
		if file_object.has("validator_id"):
			if not file_object["validator_id"] is String or not DefinitionIdValidator.is_valid(String(file_object["validator_id"])):
				errors.append("%s.validator_id必须是稳定小写定义ID。" % context)
			else:
				definition.validator_id = StringName(file_object["validator_id"])
				if definition.validator_id != &"m2_scenario_v2" and definition.validator_id != &"m3_scenario_v3" and definition.validator_id != &"m3_scenario_v4" and definition.validator_id != &"m3_scenario_v5":
					errors.append("%s.validator_id未知：%s。" % [context, definition.validator_id])
		if not catalog.has_file(definition.id):
			catalog.register_file_definition(definition)

	if catalog.get_file_count() == 0:
		errors.append("数据清单至少必须声明一个配置文件。")


func _read_csv_schema(raw: Dictionary, definition: ConfigFileDefinition, context: String, errors: Array[String]) -> void:
	if not raw.has("columns") or not raw["columns"] is Array or raw["columns"].is_empty():
		errors.append("%s.columns必须是非空数组。" % context)
		return
	var seen_columns: Dictionary = {}
	for column_index: int in range(raw["columns"].size()):
		var raw_column: Variant = raw["columns"][column_index]
		var column_context := "%s.columns[%d]" % [context, column_index]
		if not raw_column is Dictionary:
			errors.append("%s必须是JSON对象。" % column_context)
			continue
		var column: Dictionary = raw_column
		_validate_keys(column, COLUMN_REQUIRED_KEYS, COLUMN_OPTIONAL_KEYS, column_context, errors)
		if not _has_required_keys(column, COLUMN_REQUIRED_KEYS):
			continue
		var name := String(column["name"])
		var type_name := String(column["type"])
		if name.is_empty() or seen_columns.has(name):
			errors.append("%s的字段名为空或重复：%s。" % [column_context, name])
		seen_columns[name] = true
		if type_name != "int" and type_name != "bool" and type_name != "string" and type_name != "definition_id":
			errors.append("%s.type必须为int、bool、string或definition_id。" % column_context)
		if column.has("min") and not _is_json_integer(column["min"]):
			errors.append("%s.min必须是整数。" % column_context)
		if column.has("max") and not _is_json_integer(column["max"]):
			errors.append("%s.max必须是整数。" % column_context)
		if column.has("allow_empty") and not column["allow_empty"] is bool:
			errors.append("%s.allow_empty必须是布尔值。" % column_context)
		if column.has("allowed_values"):
			_validate_allowed_values(column, type_name, column_context, errors)
		definition.columns.append(column.duplicate(true))

	if not raw.has("primary_key") or not raw["primary_key"] is Array or raw["primary_key"].is_empty():
		errors.append("%s.primary_key必须是非空数组。" % context)
	else:
		for value: Variant in raw["primary_key"]:
			var column_name := String(value)
			if not seen_columns.has(column_name):
				errors.append("%s.primary_key引用未知字段：%s。" % [context, column_name])
			definition.primary_key.append(column_name)

	if raw.has("references"):
		if not raw["references"] is Array:
			errors.append("%s.references必须是数组。" % context)
		else:
			for reference_index: int in range(raw["references"].size()):
				var raw_reference: Variant = raw["references"][reference_index]
				var reference_context := "%s.references[%d]" % [context, reference_index]
				if not raw_reference is Dictionary:
					errors.append("%s必须是JSON对象。" % reference_context)
					continue
				var reference: Dictionary = raw_reference
				_validate_keys(reference, REFERENCE_REQUIRED_KEYS, REFERENCE_OPTIONAL_KEYS, reference_context, errors)
				if reference.has("allow_empty") and not reference["allow_empty"] is bool:
					errors.append("%s.allow_empty必须是布尔值。" % reference_context)
				definition.references.append(reference.duplicate(true))


func _read_json_schema(raw: Dictionary, definition: ConfigFileDefinition, context: String, errors: Array[String]) -> void:
	if not raw.has("root_type") or not raw["root_type"] is String:
		errors.append("%s.root_type必须声明为dictionary或array。" % context)
		return
	definition.root_type = StringName(raw["root_type"])
	if definition.root_type != &"dictionary" and definition.root_type != &"array":
		errors.append("%s.root_type必须为dictionary或array。" % context)


func _load_declared_files(catalog: ConfigCatalog, errors: Array[String]) -> void:
	for file_id: StringName in catalog.get_file_ids_in_load_order():
		var definition := catalog.get_file_definition(file_id)
		if not FileAccess.file_exists(definition.path):
			errors.append("配置文件不存在：%s。" % definition.path)
			continue
		var actual_hash := FileAccess.get_sha256(definition.path).to_lower()
		if actual_hash != definition.sha256:
			errors.append("配置文件哈希不匹配：%s，期望=%s，实际=%s。" % [definition.id, definition.sha256, actual_hash])
			continue
		if definition.format == &"csv":
			var rows := _load_csv(definition, errors)
			catalog.store_csv_table(file_id, rows)
		else:
			var document: Variant = _load_json(definition, errors)
			if document != null and (definition.validator_id == &"m2_scenario_v2" or definition.validator_id == &"m3_scenario_v3" or definition.validator_id == &"m3_scenario_v4" or definition.validator_id == &"m3_scenario_v5"):
				errors.append_array(DEFAULT_SCENARIO_VALIDATOR.validate(document, catalog))
			if errors.is_empty():
				catalog.store_json_document(file_id, document)


func _load_csv(definition: ConfigFileDefinition, errors: Array[String]) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var file := FileAccess.open(definition.path, FileAccess.READ)
	if file == null:
		errors.append("无法打开CSV：%s。" % definition.path)
		return rows
	var header := file.get_csv_line()
	if header.size() != definition.columns.size():
		errors.append("CSV表头字段数与schema不符：%s。" % definition.id)
		return rows
	for column_index: int in range(definition.columns.size()):
		if header[column_index] != String(definition.columns[column_index]["name"]):
			errors.append("CSV表头未知、缺失或顺序错误：%s第%d列。" % [definition.id, column_index + 1])
			return rows

	var seen_primary_keys: Dictionary = {}
	var row_number: int = 1
	while not file.eof_reached():
		var cells := file.get_csv_line()
		row_number += 1
		if cells.size() == 1 and cells[0].strip_edges().is_empty():
			continue
		if cells.size() != definition.columns.size():
			errors.append("%s第%d行字段数与schema不符。" % [definition.id, row_number])
			continue
		var row: Dictionary = {}
		var row_valid := true
		for column_index: int in range(definition.columns.size()):
			var column: Dictionary = definition.columns[column_index]
			var converted := _convert_csv_value(cells[column_index], column, definition.id, row_number, errors)
			if not converted["valid"]:
				row_valid = false
			else:
				row[column["name"]] = converted["value"]
		if not row_valid:
			continue
		var primary_key := _compose_key(row, definition.primary_key)
		if seen_primary_keys.has(primary_key):
			errors.append("%s第%d行主键重复：%s。" % [definition.id, row_number, primary_key])
			continue
		seen_primary_keys[primary_key] = true
		rows.append(row)
	return rows


func _convert_csv_value(value: String, column: Dictionary, file_id: StringName, row_number: int, errors: Array[String]) -> Dictionary:
	var type_name := String(column["type"])
	var context := "%s第%d行字段%s" % [file_id, row_number, column["name"]]
	if type_name == "int":
		if not value.is_valid_int():
			errors.append("%s必须是整数。" % context)
			return {"valid": false}
		var int_value := value.to_int()
		if column.has("min") and int_value < int(column["min"]):
			errors.append("%s低于最小值%d。" % [context, int(column["min"])])
			return {"valid": false}
		if column.has("max") and int_value > int(column["max"]):
			errors.append("%s高于最大值%d。" % [context, int(column["max"])])
			return {"valid": false}
		return _accept_converted_value(int_value, column, context, errors)
	if type_name == "bool":
		if value != "true" and value != "false":
			errors.append("%s必须为true或false。" % context)
			return {"valid": false}
		return _accept_converted_value(value == "true", column, context, errors)
	if type_name == "definition_id":
		if value.is_empty() and bool(column.get("allow_empty", false)):
			return _accept_converted_value(StringName(), column, context, errors)
		if not DefinitionIdValidator.is_valid(value):
			errors.append("%s必须是稳定小写定义ID。" % context)
			return {"valid": false}
		return _accept_converted_value(StringName(value), column, context, errors)
	var allow_empty: bool = bool(column.get("allow_empty", false))
	if value.is_empty() and not allow_empty:
		errors.append("%s不得为空。" % context)
		return {"valid": false}
	return _accept_converted_value(value, column, context, errors)


func _validate_allowed_values(column: Dictionary, type_name: String, context: String, errors: Array[String]) -> void:
	if not column["allowed_values"] is Array or column["allowed_values"].is_empty():
		errors.append("%s.allowed_values必须是非空数组。" % context)
		return
	var seen: Dictionary = {}
	for raw_value: Variant in column["allowed_values"]:
		var is_valid_type := false
		match type_name:
			"int":
				is_valid_type = _is_json_integer(raw_value)
			"bool":
				is_valid_type = raw_value is bool
			"string", "definition_id":
				is_valid_type = raw_value is String
		if not is_valid_type:
			errors.append("%s.allowed_values包含与字段类型不匹配的值。" % context)
			continue
		if type_name == "definition_id" and not DefinitionIdValidator.is_valid(String(raw_value)):
			errors.append("%s.allowed_values包含非法定义ID：%s。" % [context, raw_value])
			continue
		var key := "%s:%s" % [typeof(raw_value), str(raw_value)]
		if seen.has(key):
			errors.append("%s.allowed_values包含重复值：%s。" % [context, raw_value])
		seen[key] = true


func _accept_converted_value(value: Variant, column: Dictionary, context: String, errors: Array[String]) -> Dictionary:
	if not column.has("allowed_values"):
		return {"valid": true, "value": value}
	for raw_allowed: Variant in column["allowed_values"]:
		if value is StringName and raw_allowed is String and String(value) == raw_allowed:
			return {"valid": true, "value": value}
		if value == raw_allowed:
			return {"valid": true, "value": value}
	errors.append("%s不在允许值范围内：%s。" % [context, str(value)])
	return {"valid": false}


func _load_json(definition: ConfigFileDefinition, errors: Array[String]) -> Variant:
	var text := _read_text_file(definition.path, errors)
	if text.is_empty() and not errors.is_empty():
		return null
	var parser := JSON.new()
	if parser.parse(text) != OK:
		errors.append("JSON配置%s解析失败，第%d行：%s" % [definition.id, parser.get_error_line(), parser.get_error_message()])
		return null
	if definition.root_type == &"dictionary" and not parser.data is Dictionary:
		errors.append("JSON配置%s根节点必须是对象。" % definition.id)
	if definition.root_type == &"array" and not parser.data is Array:
		errors.append("JSON配置%s根节点必须是数组。" % definition.id)
	return parser.data


func _validate_references(catalog: ConfigCatalog, errors: Array[String]) -> void:
	for source_file_id: StringName in catalog.get_file_ids_in_load_order():
		var source_definition := catalog.get_file_definition(source_file_id)
		if source_definition.format != &"csv":
			continue
		var source_rows := catalog.get_csv_rows(source_file_id)
		for reference: Dictionary in source_definition.references:
			if not _reference_shape_is_valid(reference, source_definition, catalog, errors):
				continue
			var target_file_id := StringName(reference["target_file_id"])
			var target_rows := catalog.get_csv_rows(target_file_id)
			var target_keys: Dictionary = {}
			var target_columns: Array[String] = []
			for value: Variant in reference["target_columns"]:
				target_columns.append(String(value))
			for target_row: Dictionary in target_rows:
				target_keys[_compose_key(target_row, target_columns)] = true
			var source_columns: Array[String] = []
			for value: Variant in reference["source_columns"]:
				source_columns.append(String(value))
			for source_row: Dictionary in source_rows:
				var empty_source_count := 0
				for source_column: String in source_columns:
					if str(source_row.get(source_column, "")).is_empty():
						empty_source_count += 1
				if bool(reference.get("allow_empty", false)) and empty_source_count == source_columns.size():
					continue
				if empty_source_count > 0:
					errors.append("非法引用：%s的复合外键不得部分为空。" % source_file_id)
					continue
				var source_key := _compose_key(source_row, source_columns)
				if not target_keys.has(source_key):
					errors.append("非法引用：%s(%s) -> %s。" % [source_file_id, source_key, target_file_id])


func _reference_shape_is_valid(reference: Dictionary, source_definition: ConfigFileDefinition, catalog: ConfigCatalog, errors: Array[String]) -> bool:
	if not _has_required_keys(reference, REFERENCE_REQUIRED_KEYS):
		return false
	if not reference["source_columns"] is Array or not reference["target_columns"] is Array:
		errors.append("引用的source_columns和target_columns必须是数组。")
		return false
	if reference["source_columns"].is_empty() or reference["source_columns"].size() != reference["target_columns"].size():
		errors.append("引用两端字段数必须相同且非空。")
		return false
	if reference.has("allow_empty") and not reference["allow_empty"] is bool:
		return false
	var target_id := StringName(reference["target_file_id"])
	if not catalog.has_file(target_id):
		errors.append("引用目标文件不存在：%s。" % target_id)
		return false
	var target_definition := catalog.get_file_definition(target_id)
	if target_definition.format != &"csv":
		errors.append("引用目标必须是CSV：%s。" % target_id)
		return false
	for value: Variant in reference["source_columns"]:
		if not _definition_has_column(source_definition, String(value)):
			errors.append("引用源字段不存在：%s.%s。" % [source_definition.id, value])
			return false
	for value: Variant in reference["target_columns"]:
		if not _definition_has_column(target_definition, String(value)):
			errors.append("引用目标字段不存在：%s.%s。" % [target_id, value])
			return false
	return true


func _definition_has_column(definition: ConfigFileDefinition, column_name: String) -> bool:
	for column: Dictionary in definition.columns:
		if column["name"] == column_name:
			return true
	return false


func _compose_key(row: Dictionary, columns: Array[String]) -> String:
	var parts := PackedStringArray()
	for column_name: String in columns:
		parts.append(str(row.get(column_name, "")))
	return "\u001f".join(parts)


func _read_text_file(path: String, errors: Array[String]) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		errors.append("无法打开配置文件：%s。" % path)
		return ""
	return file.get_as_text()


func _validate_keys(value: Dictionary, required: Array[String], optional: Array[String], context: String, errors: Array[String]) -> void:
	for required_key: String in required:
		if not value.has(required_key):
			errors.append("%s缺少字段：%s。" % [context, required_key])
	var allowed := required.duplicate()
	allowed.append_array(optional)
	for raw_key: Variant in value.keys():
		var key := String(raw_key)
		if not allowed.has(key):
			errors.append("%s包含未知字段：%s。" % [context, key])


func _has_required_keys(value: Dictionary, required: Array[String]) -> bool:
	for key: String in required:
		if not value.has(key):
			return false
	return true


func _is_json_integer(value: Variant) -> bool:
	return (value is int) or (value is float and is_equal_approx(value, round(value)))


func _validate_rules_compatibility(catalog: ConfigCatalog, errors: Array[String]) -> void:
	if catalog.minimum_rules_version.is_empty() or catalog.maximum_rules_version_exclusive.is_empty():
		return
	var current := _parse_semver(CURRENT_RULES_VERSION, "CURRENT_RULES_VERSION", errors)
	var minimum := _parse_semver(catalog.minimum_rules_version, "minimum_rules_version", errors)
	var maximum := _parse_semver(catalog.maximum_rules_version_exclusive, "maximum_rules_version_exclusive", errors)
	if current.is_empty() or minimum.is_empty() or maximum.is_empty():
		return
	if _compare_semver(minimum, maximum) >= 0:
		errors.append("规则兼容区间必须满足minimum < maximum_exclusive。")
		return
	if _compare_semver(current, minimum) < 0 or _compare_semver(current, maximum) >= 0:
		errors.append("当前规则版本%s不在数据兼容区间[%s, %s)内。" % [
			CURRENT_RULES_VERSION,
			catalog.minimum_rules_version,
			catalog.maximum_rules_version_exclusive,
		])


func _parse_semver(version: String, context: String, errors: Array[String]) -> Array[int]:
	var result: Array[int] = []
	var parts := version.split(".")
	if parts.size() != 3:
		errors.append("%s必须使用major.minor.patch格式：%s。" % [context, version])
		return result
	for part: String in parts:
		if not part.is_valid_int() or part.to_int() < 0:
			errors.append("%s必须使用非负整数major.minor.patch格式：%s。" % [context, version])
			return []
		result.append(part.to_int())
	return result


func _compare_semver(left: Array[int], right: Array[int]) -> int:
	for index: int in range(3):
		if left[index] < right[index]:
			return -1
		if left[index] > right[index]:
			return 1
	return 0
