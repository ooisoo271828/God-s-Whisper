class_name OrganizationState
extends RefCounted

# 批次B / #94：宗门生命周期状态机（active → declining → dissolved）
const ALLOWED_LIFECYCLE_STATUSES: Array[StringName] = [&"active", &"declining", &"dissolved"]

var runtime_id: int = 0
var definition_id: StringName = &""
var display_name: String = ""
var lifecycle_status: StringName = &"active"
# S8 A：立宗时刻（新生保护期判定用——立宗后 12 月内不触发 declining）。
var founded_sim_tick: int = 0
var decline_started_sim_tick: int = 0
var dissolved_sim_tick: int = 0
var dissolve_reason_code: StringName = &""
var peak_alive_member_count: int = 0
var peak_territory_cell_count: int = 0
var manager_character_runtime_id: int = 0
var base_location_runtime_id: int = 0
var territory_cell_runtime_ids: Array[int] = []
var member_character_runtime_ids: Array[int] = []
var resources: Dictionary = {}
var position_appointments: Array[RefCounted] = []
var reports: Array[RefCounted] = []
var issues: Array[RefCounted] = []
var last_affair_review: Dictionary = {}
var decisions: Array[RefCounted] = []
var reservations: Array[RefCounted] = []
var last_decision_review: Dictionary = {}
var tasks: Array[RefCounted] = []
var task_participant_slots: Array[RefCounted] = []
var shop_listings: Array[RefCounted] = []  # 批次4 / 4B：宗门商店条目（真实库存上架，点券回笼）
var last_task_review: Dictionary = {}
var task_quota_usage: Dictionary = {}    # 本季已发布任务数：{quota_tier: count}（3C 任务配额）
var task_quota_quarter_key: String = ""  # 配额所属季度标识（跨季重置，防重复计数）
var merit_value_by_character: Dictionary = {}
var contribution_points_by_character: Dictionary = {}
var task_account_entries: Array[Dictionary] = []
var last_recruitment_review: Dictionary = {}


func is_dissolved() -> bool:
	return lifecycle_status == &"dissolved"


func is_operational() -> bool:
	return lifecycle_status != &"dissolved"


func to_canonical_dict() -> Dictionary:
	var territory := territory_cell_runtime_ids.duplicate()
	territory.sort()
	var members := member_character_runtime_ids.duplicate()
	members.sort()
	var canonical_appointments: Array[Dictionary] = []
	for appointment: RefCounted in position_appointments:
		canonical_appointments.append(appointment.to_canonical_dict())
	canonical_appointments.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return int(left["runtime_id"]) < int(right["runtime_id"]))
	var canonical_reports: Array[Dictionary] = []
	for report: RefCounted in reports:
		canonical_reports.append(report.to_canonical_dict())
	canonical_reports.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return int(left["runtime_id"]) < int(right["runtime_id"]))
	var canonical_issues: Array[Dictionary] = []
	for issue: RefCounted in issues:
		canonical_issues.append(issue.to_canonical_dict())
	canonical_issues.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return int(left["runtime_id"]) < int(right["runtime_id"]))
	var canonical_decisions: Array[Dictionary] = []
	for decision: RefCounted in decisions:
		canonical_decisions.append(decision.to_canonical_dict())
	canonical_decisions.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return int(left["runtime_id"]) < int(right["runtime_id"]))
	var canonical_reservations: Array[Dictionary] = []
	for reservation: RefCounted in reservations:
		canonical_reservations.append(reservation.to_canonical_dict())
	canonical_reservations.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return int(left["runtime_id"]) < int(right["runtime_id"]))
	var canonical_tasks: Array[Dictionary] = []
	for task: RefCounted in tasks:
		canonical_tasks.append(task.to_canonical_dict())
	canonical_tasks.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return int(left["runtime_id"]) < int(right["runtime_id"]))
	var canonical_task_slots: Array[Dictionary] = []
	for slot: RefCounted in task_participant_slots:
		canonical_task_slots.append(slot.to_canonical_dict())
	canonical_task_slots.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return int(left["runtime_id"]) < int(right["runtime_id"]))
	var canonical_shop_listings: Array[Dictionary] = []
	for listing: RefCounted in shop_listings:
		canonical_shop_listings.append(listing.to_canonical_dict())
	canonical_shop_listings.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return int(left["runtime_id"]) < int(right["runtime_id"]))
	var canonical_account_entries := task_account_entries.duplicate(true)
	canonical_account_entries.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return int(left["runtime_id"]) < int(right["runtime_id"]))
	return {
		"base_location_runtime_id": base_location_runtime_id,
		"contribution_points_by_character": contribution_points_by_character.duplicate(true),
		"decline_started_sim_tick": decline_started_sim_tick,
		"definition_id": String(definition_id),
		"display_name": display_name,
		"dissolve_reason_code": String(dissolve_reason_code),
		"dissolved_sim_tick": dissolved_sim_tick,
		"founded_sim_tick": founded_sim_tick,
		"decisions": canonical_decisions,
		"issues": canonical_issues,
		"last_affair_review": last_affair_review.duplicate(true),
		"last_decision_review": last_decision_review.duplicate(true),
		"last_task_review": last_task_review.duplicate(true),
		"last_recruitment_review": last_recruitment_review.duplicate(true),
		"lifecycle_status": String(lifecycle_status),
		"manager_character_runtime_id": manager_character_runtime_id,
		"merit_value_by_character": merit_value_by_character.duplicate(true),
		"member_character_runtime_ids": members,
		"peak_alive_member_count": peak_alive_member_count,
		"peak_territory_cell_count": peak_territory_cell_count,
		"position_appointments": canonical_appointments,
		"reports": canonical_reports,
		"reservations": canonical_reservations,
		"resources": resources.duplicate(true),
		"runtime_id": runtime_id,
		"shop_listings": canonical_shop_listings,
		"territory_cell_runtime_ids": territory,
		"task_participant_slots": canonical_task_slots,
		"task_account_entries": canonical_account_entries,
		"task_quota_quarter_key": task_quota_quarter_key,
		"task_quota_usage": task_quota_usage.duplicate(true),
		"tasks": canonical_tasks,
	}
