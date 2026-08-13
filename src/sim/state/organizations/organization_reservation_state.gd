class_name OrganizationReservationState
extends RefCounted

const ALLOWED_KINDS: Array[StringName] = [&"character_slot", &"item_exclusive", &"budget_amount", &"management_time", &"rice_amount"]
const ALLOWED_SUBJECT_KINDS: Array[StringName] = [&"character", &"item", &"organization"]
const ALLOWED_STATUSES: Array[StringName] = [&"proposed", &"active", &"consumed", &"released", &"expired", &"violated"]

var runtime_id: int = 0
var organization_runtime_id: int = 0
var decision_runtime_id: int = 0
var reservation_kind: StringName = &""
var reservation_key: String = ""
var subject_kind: StringName = &""
var subject_runtime_id: int = 0
var amount: int = 0
var exclusive: bool = false
var period_start_sim_tick: int = 0
var period_end_sim_tick: int = 0
var status: StringName = &"proposed"
var created_sim_tick: int = 0
var activated_sim_tick: int = -1
var ended_sim_tick: int = -1
var revision: int = 1
var last_result_code: StringName = &""


func is_blocking() -> bool:
	return status in [&"proposed", &"active"]


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or organization_runtime_id <= 0 or decision_runtime_id <= 0 or reservation_key.is_empty():
		errors.append("%s预留身份、宗门、决议或键非法。" % context)
	if not ALLOWED_KINDS.has(reservation_kind) or not ALLOWED_SUBJECT_KINDS.has(subject_kind):
		errors.append("%s预留类型或主题类型非法。" % context)
	# 招募决议（recruit_disciple）的预算预留 amount 合法为 0（零预算游说）；其余预留类型仍须为正数。
	if subject_runtime_id <= 0 or amount < 0 or (amount == 0 and reservation_kind != &"budget_amount"):
		errors.append("%s预留主题或数量非法。" % context)
	if period_start_sim_tick < 0 or period_end_sim_tick < period_start_sim_tick or created_sim_tick < 0:
		errors.append("%s预留时间区间非法。" % context)
	if not ALLOWED_STATUSES.has(status) or revision <= 0:
		errors.append("%s预留状态或修订号非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"activated_sim_tick": activated_sim_tick,
		"amount": amount,
		"created_sim_tick": created_sim_tick,
		"decision_runtime_id": decision_runtime_id,
		"ended_sim_tick": ended_sim_tick,
		"exclusive": exclusive,
		"last_result_code": String(last_result_code),
		"organization_runtime_id": organization_runtime_id,
		"period_end_sim_tick": period_end_sim_tick,
		"period_start_sim_tick": period_start_sim_tick,
		"reservation_key": reservation_key,
		"reservation_kind": String(reservation_kind),
		"revision": revision,
		"runtime_id": runtime_id,
		"status": String(status),
		"subject_kind": String(subject_kind),
		"subject_runtime_id": subject_runtime_id,
	}
