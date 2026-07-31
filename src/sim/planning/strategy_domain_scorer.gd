class_name StrategyDomainScorer
extends RefCounted

const CONTINUITY_BONUS: int = 16
const ACCUMULATION_GAIN_PER_ACTION: int = 4
const MAX_ACCUMULATION_GAIN: int = 16
const SATIATION_START_AFTER: int = 2  # 第 2 次连续后开始渐进厌倦（调参 3→2）
const SATIATION_PENALTY_PER_ACTION: int = 12
const SATIATION_HARD_LIMIT: int = 3   # 连续 3 次同行为后强制切换方向（调参 4→3）
const SATIATION_HARD_PENALTY: int = -200

# 投入型行为：持续重复体现积累成长
const ACCUMULATING_JOB_TYPES: Array[StringName] = [
	&"cultivate", &"information", &"routine", &"recover",
]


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
		# 积累收益 + 饱和厌倦（行为类型级）：坚持有回报，但长期单一会强制换向
		var expected_job_type := _job_type_for_step(StringName(candidate["plan_step_kind"]))
		var consecutive := _recent_consecutive_same_job_count(character.decision_state.jobs, expected_job_type)
		var accumulation_gain := 0
		var satiation_penalty := 0
		if consecutive > 0:
			if ACCUMULATING_JOB_TYPES.has(expected_job_type):
				accumulation_gain = mini(MAX_ACCUMULATION_GAIN, consecutive * ACCUMULATION_GAIN_PER_ACTION)
			if consecutive >= SATIATION_HARD_LIMIT:
				satiation_penalty = SATIATION_HARD_PENALTY
			elif consecutive > SATIATION_START_AFTER:
				satiation_penalty = -((consecutive - SATIATION_START_AFTER) * SATIATION_PENALTY_PER_ACTION)
		factors["accumulation_gain"] = accumulation_gain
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
	return &""
