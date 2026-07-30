class_name OrganizationReportState
extends RefCounted

const ALLOWED_STATUSES: Array[StringName] = [&"draft", &"sent", &"delivered", &"expired", &"withdrawn"]
const ALLOWED_SUBJECT_KINDS: Array[StringName] = [&"organization", &"character", &"location", &"item"]

var runtime_id: int = 0
var definition_id: StringName = &""
var organization_runtime_id: int = 0
var domain_id: StringName = &""
var reporter_character_runtime_id: int = 0
var recipient_appointment_runtime_id: int = 0
var subject_kind: StringName = &""
var subject_runtime_id: int = 0
var fact_summary_code: StringName = &""
var evidence_event_ids: Array[int] = []
var created_sim_tick: int = 0
var sent_sim_tick: int = 0
var delivered_sim_tick: int = 0
var expires_sim_tick: int = 0
var status: StringName = &"draft"
var revision: int = 1


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or definition_id.is_empty() or organization_runtime_id <= 0 or domain_id.is_empty():
		errors.append("%s报告必须有运行ID、定义ID、宗门和领域。" % context)
	if reporter_character_runtime_id <= 0 or recipient_appointment_runtime_id <= 0:
		errors.append("%s报告必须有报告人和接收任职。" % context)
	if not ALLOWED_SUBJECT_KINDS.has(subject_kind) or subject_runtime_id <= 0 or fact_summary_code.is_empty():
		errors.append("%s报告主题或事实摘要非法。" % context)
	if created_sim_tick < 0 or sent_sim_tick < created_sim_tick or delivered_sim_tick < sent_sim_tick:
		errors.append("%s报告送达时间顺序非法。" % context)
	if expires_sim_tick > 0 and expires_sim_tick < delivered_sim_tick:
		errors.append("%s报告过期时刻早于送达时刻。" % context)
	if not ALLOWED_STATUSES.has(status) or revision <= 0:
		errors.append("%s报告状态或修订号非法。" % context)
	var seen_events: Dictionary = {}
	for event_id: int in evidence_event_ids:
		if event_id <= 0 or seen_events.has(event_id):
			errors.append("%s报告证据事件包含非法或重复运行ID。" % context)
			break
		seen_events[event_id] = true
	return errors


func to_canonical_dict() -> Dictionary:
	var evidence := evidence_event_ids.duplicate()
	evidence.sort()
	return {
		"created_sim_tick": created_sim_tick,
		"definition_id": String(definition_id),
		"delivered_sim_tick": delivered_sim_tick,
		"domain_id": String(domain_id),
		"evidence_event_ids": evidence,
		"expires_sim_tick": expires_sim_tick,
		"fact_summary_code": String(fact_summary_code),
		"organization_runtime_id": organization_runtime_id,
		"recipient_appointment_runtime_id": recipient_appointment_runtime_id,
		"reporter_character_runtime_id": reporter_character_runtime_id,
		"revision": revision,
		"runtime_id": runtime_id,
		"sent_sim_tick": sent_sim_tick,
		"status": String(status),
		"subject_kind": String(subject_kind),
		"subject_runtime_id": subject_runtime_id,
	}
