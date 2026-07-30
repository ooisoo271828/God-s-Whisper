class_name StrategyDomainScorer
extends RefCounted

const CONTINUITY_BONUS: int = 16
const REPETITION_PENALTY_PER_ACTION: int = 8
const MAX_REPETITION_PENALTY: int = 80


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
		var recent_same_action_count := _recent_same_action_count(
			character.decision_state.jobs,
			_job_type_for_step(StringName(candidate["plan_step_kind"]))
		)
		factors["repetition_penalty"] = -mini(MAX_REPETITION_PENALTY, recent_same_action_count * REPETITION_PENALTY_PER_ACTION)
		var total := 0
		for value: Variant in factors.values():
			total += int(value)
		candidate["score"] = total
		candidate["score_factors"] = factors
		candidate["continuity_bonus"] = continuity_bonus
		result.append(candidate)
	return result


func _personality_factor(personality: Dictionary, key: String, weight: int) -> int:
	return int((int(personality.get(key, 50)) - 50) * weight / 10.0)


func _recent_same_action_count(jobs: Array, expected_job_type: StringName) -> int:
	if expected_job_type.is_empty():
		return 0
	var result := 0
	for index: int in range(jobs.size() - 1, -1, -1):
		var job: Variant = jobs[index]
		if job.status not in [&"succeeded", &"failed", &"interrupted", &"cancelled"]:
			continue
		if job.source_organization_task_runtime_id > 0 or job.source_organization_decision_runtime_id > 0:
			continue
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
		&"move_explore", &"move_resource": return &"move"
		&"gather_resource": return &"gather_resource"
		&"study": return &"information"
		&"attempt_challenge": return &"wilderness_challenge"
	return &""
