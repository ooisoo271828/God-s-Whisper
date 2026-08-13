class_name CharacterJobState
extends RefCounted

const ALLOWED_TYPES: Array[StringName] = [&"cultivate", &"move", &"recover", &"gather_resource", &"socialize", &"information", &"routine", &"wilderness_challenge", &"organization_management", &"organization_task_pickup", &"organization_task_deliver", &"study_technique", &"write_technique", &"substage_breakthrough", &"realm_breakthrough", &"use_lifespan_pill", &"investigate_trace", &"scan_storage", &"pickup_item"]
const PERCEPTION_JOB_TYPES: Array[StringName] = [&"investigate_trace", &"scan_storage"]
# 机会型行为：由空闲钩子驱动（眼前有无主之物就顺手取走），无策略/计划步骤来源，引用校验同感知行为豁免。
const OPPORTUNISTIC_JOB_TYPES: Array[StringName] = [&"pickup_item"]
const GROWTH_JOB_TYPES: Array[StringName] = [&"study_technique", &"write_technique", &"substage_breakthrough", &"realm_breakthrough", &"use_lifespan_pill"]
const ALLOWED_STATUSES: Array[StringName] = [&"scheduled", &"running", &"interrupted", &"succeeded", &"failed", &"cancelled"]
const ALLOWED_INTERRUPT_POLICIES: Array[StringName] = [&"immediate", &"checkpoint", &"locked"]

var runtime_id: int = 0
var job_type: StringName = &""
var source_strategy_runtime_id: int = 0
var source_plan_step_runtime_id: int = 0
var source_organization_decision_runtime_id: int = 0
var source_organization_task_runtime_id: int = 0
var source_task_commitment_runtime_id: int = 0
var status: StringName = &"scheduled"
var workload: int = 0
var progress: int = 0
var effective_speed: int = 1
var created_sim_tick: int = 0
var started_sim_tick: int = -1
var last_update_sim_tick: int = 0
var expected_completion_sim_tick: int = -1
var interrupt_policy: StringName = &"immediate"
var progress_retention_percent: int = 100
var origin_location_runtime_id: int = 0
var target_location_runtime_id: int = 0
var route_runtime_id: int = 0
# 6B.4 逐段移动：路径起止亚格（确定性可据起止点重算路径，无需存档整条路径）
var travel_start_x: int = 0
var travel_start_y: int = 0
var travel_goal_x: int = 0
var travel_goal_y: int = 0
var target_character_runtime_id: int = 0
var target_item_runtime_id: int = 0
var target_chapter_ids: Array[StringName] = []
var target_realm_definition_id: StringName = &""
var target_substage_index: int = 0
var reserved_immortal_qi_units: int = 0
var reserved_spirit_stone_cost: int = 0  # 2026-08-12 缺陷#3：小境突破灵石消耗预留
var is_fallback: bool = false
var fallback_reason_code: StringName = &""
var challenge_definition_id: StringName = &""
var resolution_audit: Dictionary = {}
var result_code: StringName = &""
var interrupt_reason_code: StringName = &""
var revision: int = 1


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or not ALLOWED_TYPES.has(job_type):
		errors.append("%s Job 必须有运行ID和合法类型。" % context)
	if job_type == &"organization_management" and source_organization_decision_runtime_id <= 0:
		errors.append("%s组织管理 Job 必须引用宗门决议。" % context)
	elif source_organization_task_runtime_id > 0 and source_task_commitment_runtime_id <= 0:
		errors.append("%s组织任务 Job 必须引用任务承诺。" % context)
	elif job_type not in GROWTH_JOB_TYPES and job_type != &"organization_management" and job_type not in PERCEPTION_JOB_TYPES and job_type not in OPPORTUNISTIC_JOB_TYPES and source_organization_task_runtime_id <= 0 and (source_strategy_runtime_id <= 0 or source_plan_step_runtime_id <= 0):
		errors.append("%s Job 必须引用策略和计划步骤。" % context)
	if not ALLOWED_STATUSES.has(status) or not ALLOWED_INTERRUPT_POLICIES.has(interrupt_policy):
		errors.append("%s Job 状态或中断策略非法。" % context)
	if workload <= 0 or progress < 0 or progress > workload or effective_speed <= 0:
		errors.append("%s Job 工作量、进度或速度非法。" % context)
	if created_sim_tick < 0 or last_update_sim_tick < created_sim_tick or revision <= 0:
		errors.append("%s Job 时刻或修订号非法。" % context)
	if progress_retention_percent < 0 or progress_retention_percent > 100:
		errors.append("%s Job 进度保留率非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"created_sim_tick": created_sim_tick,
		"challenge_definition_id": String(challenge_definition_id),
		"effective_speed": effective_speed,
		"expected_completion_sim_tick": expected_completion_sim_tick,
		"interrupt_policy": String(interrupt_policy),
		"interrupt_reason_code": String(interrupt_reason_code),
		"is_fallback": is_fallback,
		"fallback_reason_code": String(fallback_reason_code),
		"job_type": String(job_type),
		"last_update_sim_tick": last_update_sim_tick,
		"origin_location_runtime_id": origin_location_runtime_id,
		"progress": progress,
		"progress_retention_percent": progress_retention_percent,
		"result_code": String(result_code),
		"revision": revision,
		"resolution_audit": resolution_audit.duplicate(true),
		"route_runtime_id": route_runtime_id,
		"runtime_id": runtime_id,
		"source_plan_step_runtime_id": source_plan_step_runtime_id,
		"source_organization_decision_runtime_id": source_organization_decision_runtime_id,
		"source_organization_task_runtime_id": source_organization_task_runtime_id,
		"source_task_commitment_runtime_id": source_task_commitment_runtime_id,
		"source_strategy_runtime_id": source_strategy_runtime_id,
		"started_sim_tick": started_sim_tick,
		"status": String(status),
		"target_location_runtime_id": target_location_runtime_id,
		"travel_start_x": travel_start_x,
		"travel_start_y": travel_start_y,
		"travel_goal_x": travel_goal_x,
		"travel_goal_y": travel_goal_y,
		"target_character_runtime_id": target_character_runtime_id,
		"target_chapter_ids": _canonical_chapters(),
		"target_item_runtime_id": target_item_runtime_id,
		"target_realm_definition_id": String(target_realm_definition_id),
		"target_substage_index": target_substage_index,
		"reserved_immortal_qi_units": reserved_immortal_qi_units,
		"workload": workload,
	}


func _canonical_chapters() -> Array[String]:
	var result: Array[String] = []
	for chapter_id: StringName in target_chapter_ids:
		result.append(String(chapter_id))
	result.sort()
	return result
