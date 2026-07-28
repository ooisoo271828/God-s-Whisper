class_name ConfigCatalog
extends RefCounted

var manifest_schema_version: int = 0
var data_version: String = ""
var minimum_rules_version: String = ""
var maximum_rules_version_exclusive: String = ""
var calendar_profile_id: StringName = &""
var calendar_profile_version: int = 0
var manifest_hash: String = ""

var _file_definitions: Dictionary = {}
var _csv_tables: Dictionary = {}
var _json_documents: Dictionary = {}


func register_file_definition(definition: ConfigFileDefinition) -> void:
	_file_definitions[definition.id] = definition


func get_file_count() -> int:
	return _file_definitions.size()


func has_file(file_id: StringName) -> bool:
	return _file_definitions.has(file_id)


func get_file_definition(file_id: StringName) -> ConfigFileDefinition:
	return _file_definitions.get(file_id) as ConfigFileDefinition


func get_file_path(file_id: StringName) -> String:
	var definition := get_file_definition(file_id)
	return "" if definition == null else definition.path


func get_file_ids_in_load_order() -> Array[StringName]:
	var definitions: Array[ConfigFileDefinition] = []
	for value: Variant in _file_definitions.values():
		definitions.append(value as ConfigFileDefinition)
	definitions.sort_custom(func(left: ConfigFileDefinition, right: ConfigFileDefinition) -> bool:
		if left.load_order != right.load_order:
			return left.load_order < right.load_order
		return String(left.id) < String(right.id)
	)
	var result: Array[StringName] = []
	for definition: ConfigFileDefinition in definitions:
		result.append(definition.id)
	return result


func store_csv_table(file_id: StringName, rows: Array[Dictionary]) -> void:
	_csv_tables[file_id] = rows


func get_csv_rows(file_id: StringName) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var source: Array = _csv_tables.get(file_id, [])
	for row: Dictionary in source:
		result.append(row.duplicate(true))
	return result


func store_json_document(file_id: StringName, document: Variant) -> void:
	_json_documents[file_id] = document


func get_json_document(file_id: StringName) -> Variant:
	var document: Variant = _json_documents.get(file_id)
	if document is Dictionary or document is Array:
		return document.duplicate(true)
	return document
