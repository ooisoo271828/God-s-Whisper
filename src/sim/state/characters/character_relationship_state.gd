class_name CharacterRelationshipState
extends RefCounted

const ALLOWED_TARGET_KINDS: Array[StringName] = [&"character", &"organization"]

var runtime_id: int = 0
var target_kind: StringName = &""
var target_runtime_id: int = 0
var objective_structure_tags: Array[StringName] = []
var dependency_tags: Array[StringName] = []
var trust: int = 0
var closeness: int = 0
var respect: int = 0
var fear: int = 0
var resentment: int = 0


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or target_runtime_id <= 0:
		errors.append("%s关系身份和目标身份必须为正运行ID。" % context)
	if not ALLOWED_TARGET_KINDS.has(target_kind):
		errors.append("%s关系目标类型非法：%s。" % [context, target_kind])
	for value: int in [trust, closeness, respect, fear, resentment]:
		if value < 0 or value > 100:
			errors.append("%s五维主观态度必须在0—100之间。" % context)
			break
	return errors


func to_canonical_dict() -> Dictionary:
	var objective_tags := _sorted_strings(objective_structure_tags)
	var dependencies := _sorted_strings(dependency_tags)
	return {
		"closeness": closeness,
		"dependency_tags": dependencies,
		"fear": fear,
		"objective_structure_tags": objective_tags,
		"resentment": resentment,
		"respect": respect,
		"runtime_id": runtime_id,
		"target_kind": String(target_kind),
		"target_runtime_id": target_runtime_id,
		"trust": trust,
	}


func _sorted_strings(values: Array[StringName]) -> Array[String]:
	var result: Array[String] = []
	for value: StringName in values:
		result.append(String(value))
	result.sort()
	return result
