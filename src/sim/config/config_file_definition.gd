class_name ConfigFileDefinition
extends RefCounted

var id: StringName = &""
var path: String = ""
var format: StringName = &""
var schema_version: int = 0
var load_order: int = 0
var sha256: String = ""
var columns: Array[Dictionary] = []
var primary_key: Array[String] = []
var references: Array[Dictionary] = []
var root_type: StringName = &""
var validator_id: StringName = &""
