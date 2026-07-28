class_name CharacterPersonalityState
extends RefCounted

const VECTOR_SCRIPT := preload("res://src/sim/state/characters/personality_vector.gd")

var innate_base
var persistent_shaping
var external_influence


func _init() -> void:
	innate_base = VECTOR_SCRIPT.new()
	persistent_shaping = VECTOR_SCRIPT.new()
	external_influence = VECTOR_SCRIPT.new()


func get_effective_values() -> Dictionary:
	var result: Dictionary = {}
	for key: String in VECTOR_SCRIPT.DIMENSION_KEYS:
		result[key] = clampi(
			innate_base.get_dimension(key)
			+ persistent_shaping.get_dimension(key)
			+ external_influence.get_dimension(key),
			0,
			100
		)
	return result


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if not innate_base.is_within(0, 100):
		errors.append("%s先天人格基底必须在0—100之间。" % context)
	if not persistent_shaping.is_within(-100, 100):
		errors.append("%s后天人格塑形必须在-100—100之间。" % context)
	if not external_influence.is_within(-100, 100):
		errors.append("%s外部人格影响必须在-100—100之间。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"external_influence": external_influence.to_canonical_dict(),
		"innate_base": innate_base.to_canonical_dict(),
		"persistent_shaping": persistent_shaping.to_canonical_dict(),
	}
