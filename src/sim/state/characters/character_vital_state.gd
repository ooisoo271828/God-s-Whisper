class_name CharacterVitalState
extends RefCounted

var health: int = 100
var injury_severity: int = 0
var state_version: int = 0


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if health < 0 or health > 100 or injury_severity < 0 or injury_severity > 100:
		errors.append("%s生命或伤势必须在0—100之间。" % context)
	if state_version < 0:
		errors.append("%s生命状态版本不得为负。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {"health": health, "injury_severity": injury_severity, "state_version": state_version}
