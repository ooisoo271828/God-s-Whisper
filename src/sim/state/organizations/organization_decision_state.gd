class_name OrganizationDecisionState
extends RefCounted

const ALLOWED_STATUSES: Array[StringName] = [
	&"draft", &"approved", &"rejected", &"active", &"fulfilled", &"failed", &"cancelled", &"closed",
]

var runtime_id: int = 0
var organization_runtime_id: int = 0
var source_issue_runtime_id: int = 0
var decision_type: StringName = &""
var candidate_id: StringName = &""
var proposer_character_runtime_id: int = 0
var proposer_appointment_runtime_id: int = 0
var approver_character_runtime_id: int = 0
var approver_appointment_runtime_id: int = 0
var permission_basis_ids: Array[StringName] = []
var reason_code: StringName = &""
var budget_amount: int = 0
var management_workload: int = 0
var created_sim_tick: int = 0
var approved_sim_tick: int = -1
var activated_sim_tick: int = -1
var deadline_sim_tick: int = -1
var closed_sim_tick: int = -1
var status: StringName = &"draft"
var revision: int = 1
var reservation_runtime_ids: Array[int] = []
var management_job_runtime_id: int = 0
var cause_event_ids: Array[int] = []
var last_result_code: StringName = &""


func is_open() -> bool:
	return status in [&"draft", &"approved", &"active"]


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or organization_runtime_id <= 0 or source_issue_runtime_id <= 0:
		errors.append("%s决议身份、宗门或来源议题非法。" % context)
	if decision_type.is_empty() or candidate_id.is_empty() or reason_code.is_empty():
		errors.append("%s决议类型、候选或理由不得为空。" % context)
	if proposer_character_runtime_id <= 0 or proposer_appointment_runtime_id <= 0:
		errors.append("%s决议必须引用真实提出者及任职。" % context)
	if approver_character_runtime_id <= 0 or approver_appointment_runtime_id <= 0:
		errors.append("%s决议必须引用真实批准者及任职。" % context)
	if permission_basis_ids.is_empty() or budget_amount < 0 or management_workload <= 0:
		errors.append("%s决议权限依据、预算或管理工作量非法。" % context)
	if created_sim_tick < 0 or deadline_sim_tick < created_sim_tick:
		errors.append("%s决议创建或截止时刻非法。" % context)
	if not ALLOWED_STATUSES.has(status) or revision <= 0 or management_job_runtime_id <= 0:
		errors.append("%s决议状态、修订号或管理Job非法。" % context)
	if reservation_runtime_ids.size() < 3 or reservation_runtime_ids.size() > 4:
		errors.append("%s决议必须引用人物、预算和管理时间三类预留（转运另含物品预留，共四类）。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	var permissions: Array[String] = []
	for permission_id: StringName in permission_basis_ids:
		permissions.append(String(permission_id))
	permissions.sort()
	var reservation_ids := reservation_runtime_ids.duplicate()
	reservation_ids.sort()
	var event_ids := cause_event_ids.duplicate()
	event_ids.sort()
	return {
		"activated_sim_tick": activated_sim_tick,
		"approved_sim_tick": approved_sim_tick,
		"approver_appointment_runtime_id": approver_appointment_runtime_id,
		"approver_character_runtime_id": approver_character_runtime_id,
		"budget_amount": budget_amount,
		"candidate_id": String(candidate_id),
		"cause_event_ids": event_ids,
		"closed_sim_tick": closed_sim_tick,
		"created_sim_tick": created_sim_tick,
		"deadline_sim_tick": deadline_sim_tick,
		"decision_type": String(decision_type),
		"last_result_code": String(last_result_code),
		"management_job_runtime_id": management_job_runtime_id,
		"management_workload": management_workload,
		"organization_runtime_id": organization_runtime_id,
		"permission_basis_ids": permissions,
		"proposer_appointment_runtime_id": proposer_appointment_runtime_id,
		"proposer_character_runtime_id": proposer_character_runtime_id,
		"reason_code": String(reason_code),
		"reservation_runtime_ids": reservation_ids,
		"revision": revision,
		"runtime_id": runtime_id,
		"source_issue_runtime_id": source_issue_runtime_id,
		"status": String(status),
	}
