class_name PersonalityVector
extends RefCounted

# sociability（社交性）于 2026-08-10 拍板新增：驱动 G6 关系权重（§6.3，乘子 G6×2.0）
# 与 G6 周期/机会刺激频率（§4.5.4）。
const DIMENSION_KEYS: Array[String] = [
	"risk_taking", "ambition", "time_preference", "promise_keeping", "harm_attitude", "suspicion",
	"sociability",
]

var risk_taking: int = 0
var ambition: int = 0
var time_preference: int = 0
var promise_keeping: int = 0
var harm_attitude: int = 0
var suspicion: int = 0
var sociability: int = 0


func set_from_dict(values: Dictionary) -> void:
	risk_taking = int(values.get("risk_taking", 0))
	ambition = int(values.get("ambition", 0))
	time_preference = int(values.get("time_preference", 0))
	promise_keeping = int(values.get("promise_keeping", 0))
	harm_attitude = int(values.get("harm_attitude", 0))
	suspicion = int(values.get("suspicion", 0))
	sociability = int(values.get("sociability", 0))


func get_dimension(key: String) -> int:
	return int(to_canonical_dict().get(key, 0))


func is_within(minimum: int, maximum: int) -> bool:
	for key: String in DIMENSION_KEYS:
		var value := get_dimension(key)
		if value < minimum or value > maximum:
			return false
	return true


func to_canonical_dict() -> Dictionary:
	return {
		"ambition": ambition,
		"harm_attitude": harm_attitude,
		"promise_keeping": promise_keeping,
		"risk_taking": risk_taking,
		"sociability": sociability,
		"suspicion": suspicion,
		"time_preference": time_preference,
	}
