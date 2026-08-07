class_name StrategyDomainScorer
extends RefCounted

const CONTINUITY_BONUS: int = 16
const SATIATION_PENALTY_PER_ACTION: int = 12
const SATIATION_HARD_PENALTY: int = -200

# 相关性加权：选中议题所属目标类别的候选获得聚焦加成（保持“专注”但不排斥其他类别）。
const ISSUE_RELEVANCE_BONUS: int = 10
# 资源需求平衡：获取类行为（外出搞资源/功法/装备/挑战）在非稀缺时降温，
# 避免其高分(85-100)碾压修炼；真正稀缺时反而加成，体现“缺什么补什么”的合理性。
const ACQUIRE_ROUTINE_PENALTY: int = -10
const ACQUIRE_SCARCE_BONUS: int = 15
const ACQUIRE_STEP_KINDS: Array[StringName] = [
	&"gather_resource", &"move_resource", &"move_explore", &"attempt_challenge", &"move_hunt",
]

# 行为重复厌倦的数值差异：不同行为类型有不同厌倦节奏。
# [start_after, hard_limit]：连续 start_after 次后开始渐进厌倦，hard_limit 次后强制换向。
# 设计原则：所有行为都被重复厌倦覆盖（制作人批示），数值体现行为特性——
# 修炼是长周期沉浸（可坚持较久），移动/整理等快节奏行为更快厌倦。
const SATIATION_BY_JOB_TYPE: Dictionary = {
	&"cultivate": [3, 4],
	&"study_technique": [2, 3],
	&"gather_resource": [2, 3],
	&"recover": [3, 4],
	&"socialize": [2, 3],
	&"move": [2, 3],
	&"information": [2, 3],
	&"routine": [2, 3],
}
const DEFAULT_SATIATION: Array[int] = [2, 3]


func score(character: Variant, candidates: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var personality: Dictionary = character.decision_state.personality.get_effective_values()
	for raw_candidate: Dictionary in candidates:
		var candidate: Dictionary = raw_candidate.duplicate(true)
		var factors := {
			"base_score": int(candidate["base_score"]),
			"risk_taking": _personality_factor(personality, "risk_taking", int(candidate["risk_weight"])),
			"ambition": _personality_factor(personality, "ambition", int(candidate["ambition_weight"])),
			"time_preference": _personality_factor(personality, "time_preference", int(candidate["time_weight"])),
			"promise_keeping": _personality_factor(personality, "promise_keeping", int(candidate["promise_weight"])),
			"suspicion": _personality_factor(personality, "suspicion", int(candidate["suspicion_weight"])),
		}
		var continuity_bonus := 0
		if character.decision_state.current_strategy_definition_id == StringName(candidate["strategy_id"]):
			continuity_bonus = CONTINUITY_BONUS
		factors["continuity_bonus"] = continuity_bonus
		# 相关性加权：选中议题所属类别的候选获得聚焦加成（保持“专注”但不排斥其他类别）。
		var issue_relevance := int(candidate.get("issue_relevance", 0))
		factors["issue_relevance"] = issue_relevance * ISSUE_RELEVANCE_BONUS
		# 资源需求平衡：获取类行为在非稀缺时降温，稀缺时加成。
		var step_kind := StringName(candidate["plan_step_kind"])
		var resource_need := 0
		if step_kind in ACQUIRE_STEP_KINDS:
			var scarce: bool = character.cultivation_state.immortal_rice_units < character.livelihood_state.target_resource_units
			resource_need = ACQUIRE_SCARCE_BONUS if scarce else ACQUIRE_ROUTINE_PENALTY
		factors["resource_need"] = resource_need
		# 行为重复厌倦：所有行为都受饱和覆盖，数值按行为类型差异化
		var expected_job_type := _job_type_for_step(StringName(candidate["plan_step_kind"]))
		var consecutive := _recent_consecutive_same_job_count(character.decision_state.jobs, expected_job_type)
		var satiation_penalty := 0
		if consecutive > 0:
			var thresholds: Array = SATIATION_BY_JOB_TYPE.get(expected_job_type, DEFAULT_SATIATION)
			var start_after := int(thresholds[0])
			var hard_limit := int(thresholds[1])
			if consecutive >= hard_limit:
				satiation_penalty = SATIATION_HARD_PENALTY
			elif consecutive > start_after:
				satiation_penalty = -((consecutive - start_after) * SATIATION_PENALTY_PER_ACTION)
		factors["satiation_penalty"] = satiation_penalty
		# 社交受挫：连续无法找到社交对象时，社交策略失分，人物转向其他方向
		var social_frustration_penalty := 0
		if expected_job_type == &"socialize":
			var frustration_count := _recent_social_frustration_count(character.decision_state.jobs)
			if frustration_count >= 3:
				social_frustration_penalty = -120
		factors["social_frustration_penalty"] = social_frustration_penalty
		var total := 0
		for value: Variant in factors.values():
			total += int(value)
		candidate["score"] = total
		candidate["score_factors"] = factors
		candidate["continuity_bonus"] = continuity_bonus
		result.append(candidate)
	return result


func _recent_social_frustration_count(jobs: Array) -> int:
	var result := 0
	for index: int in range(jobs.size() - 1, -1, -1):
		var job: Variant = jobs[index]
		if job.status not in [&"succeeded", &"failed", &"interrupted", &"cancelled"]:
			continue
		if String(job.fallback_reason_code) in [&"no_colocated_social_target", &"seeking_social_target", &"no_social_target_anywhere"]:
			result += 1
		elif job.job_type == &"socialize":
			break
		elif job.job_type != &"move" and job.job_type != &"study":
			break
		if result >= 3:
			break
	return result


func _personality_factor(personality: Dictionary, key: String, weight: int) -> int:
	return int((int(personality.get(key, 50)) - 50) * weight / 10.0)


func _recent_consecutive_same_job_count(jobs: Array, expected_job_type: StringName) -> int:
	if expected_job_type.is_empty():
		return 0
	var result := 0
	for index: int in range(jobs.size() - 1, -1, -1):
		var job: Variant = jobs[index]
		if job.status not in [&"succeeded", &"failed", &"interrupted", &"cancelled"]:
			continue
		if job.source_organization_task_runtime_id > 0 or job.source_organization_decision_runtime_id > 0:
			break
		if job.is_fallback:
			break  # fallback 不是人物的真实选择，不计入连续投入
		if job.job_type != expected_job_type:
			break
		result += 1
	return result


func _job_type_for_step(step_kind: StringName) -> StringName:
	match step_kind:
		&"cultivate": return &"cultivate"
		&"recover": return &"recover"
		&"mentor": return &"socialize"
		&"organization_support", &"maintain": return &"routine"
		&"move_explore", &"move_resource", &"move_base", &"move_hunt": return &"move"
		&"gather_resource": return &"gather_resource"
		&"study": return &"information"
		&"attempt_challenge": return &"wilderness_challenge"
		&"study_technique": return &"study_technique"
	return &""
