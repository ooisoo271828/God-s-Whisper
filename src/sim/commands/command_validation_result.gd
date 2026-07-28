class_name CommandValidationResult
extends RefCounted

var is_accepted: bool = false
var result_code: StringName = &"unvalidated"
var error_codes: Array[StringName] = []


func reject(error_code: StringName) -> void:
	is_accepted = false
	if result_code == &"unvalidated" or result_code == &"accepted":
		result_code = error_code
	if not error_codes.has(error_code):
		error_codes.append(error_code)


func accept() -> void:
	if error_codes.is_empty():
		is_accepted = true
		result_code = &"accepted"


func get_error_code_strings() -> Array[String]:
	var result: Array[String] = []
	for error_code: StringName in error_codes:
		result.append(String(error_code))
	return result
