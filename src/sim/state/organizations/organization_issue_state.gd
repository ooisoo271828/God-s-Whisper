class_name OrganizationIssueState
extends RefCounted

const ACTIVE_STATUSES: Array[StringName] = [&"new", &"in_progress", &"deferred"]
const ALLOWED_STATUSES: Array[StringName] = [
	&"new", &"in_progress", &"deferred", &"resolved", &"invalid", &"expired",
]
const ALLOWED_PRIORITIES: Array[StringName] = [&"emergency", &"critical_timed", &"planned", &"free"]

var runtime_id: int = 0
var organization_runtime_id: int = 0
var merge_key: String = ""
var issue_type_id: StringName = &""
var domain_id: StringName = &""
var subject_kind: StringName = &""
var subject_runtime_id: int = 0
var priority_tier: StringName = &"free"
var status: StringName = &"new"
var first_seen_sim_tick: int = 0
var last_seen_sim_tick: int = 0
var deadline_sim_tick: int = -1
var revision: int = 1
var occurrence_count: int = 1
var source_report_runtime_ids: Array[int] = []
var eligible_candidates: Array[Dictionary] = []
var rejected_candidates: Array[Dictionary] = []
var evidence: Dictionary = {}
var manager_explanation: Dictionary = {}
var last_reason_code: StringName = &""
var close_reason_code: StringName = &""


func is_active() -> bool:
	return ACTIVE_STATUSES.has(status)


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or organization_runtime_id <= 0 or merge_key.is_empty() or issue_type_id.is_empty() or domain_id.is_empty():
		errors.append("%s宗门议题的身份、合并键、类型或领域非法。" % context)
	if subject_runtime_id <= 0 or subject_kind.is_empty():
		errors.append("%s宗门议题必须引用有效主题。" % context)
	if not ALLOWED_PRIORITIES.has(priority_tier):
		errors.append("%s宗门议题优先级非法：%s。" % [context, priority_tier])
	if not ALLOWED_STATUSES.has(status):
		errors.append("%s宗门议题状态非法：%s。" % [context, status])
	if first_seen_sim_tick < 0 or last_seen_sim_tick < first_seen_sim_tick:
		errors.append("%s宗门议题出现时刻非法。" % context)
	if deadline_sim_tick < -1 or revision <= 0 or occurrence_count <= 0:
		errors.append("%s宗门议题期限、修订号或出现次数非法。" % context)
	if eligible_candidates.is_empty():
		errors.append("%s宗门议题必须保留至少一个合法候选。" % context)
	# 招募议题（recruit_disciple）由宗门事务服务直接生成，不依赖前线报告，故放开来源报告硬性要求。
	if source_report_runtime_ids.is_empty() and issue_type_id != &"recruit_disciple":
		errors.append("%s宗门议题必须保留来源报告。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	var report_ids := source_report_runtime_ids.duplicate()
	report_ids.sort()
	var eligible := eligible_candidates.duplicate(true)
	eligible.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return String(left.get("candidate_id", "")) < String(right.get("candidate_id", "")))
	var rejected := rejected_candidates.duplicate(true)
	rejected.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return String(left.get("candidate_id", "")) < String(right.get("candidate_id", "")))
	return {
		"close_reason_code": String(close_reason_code),
		"deadline_sim_tick": deadline_sim_tick,
		"domain_id": String(domain_id),
		"eligible_candidates": eligible,
		"evidence": evidence.duplicate(true),
		"first_seen_sim_tick": first_seen_sim_tick,
		"issue_type_id": String(issue_type_id),
		"last_reason_code": String(last_reason_code),
		"last_seen_sim_tick": last_seen_sim_tick,
		"manager_explanation": manager_explanation.duplicate(true),
		"merge_key": merge_key,
		"occurrence_count": occurrence_count,
		"organization_runtime_id": organization_runtime_id,
		"priority_tier": String(priority_tier),
		"rejected_candidates": rejected,
		"revision": revision,
		"runtime_id": runtime_id,
		"source_report_runtime_ids": report_ids,
		"status": String(status),
		"subject_kind": String(subject_kind),
		"subject_runtime_id": subject_runtime_id,
	}
