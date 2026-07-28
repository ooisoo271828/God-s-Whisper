class_name StrategyLegalityFilter
extends RefCounted

const SUPPORTED_PLAN_STEP_KINDS: Array[StringName] = [
	&"cultivate", &"recover", &"mentor", &"organization_support", &"move_explore", &"move_resource",
	&"gather_resource", &"maintain", &"study",
	&"attempt_challenge",
]


func filter(character: Variant, candidates: Array[Dictionary]) -> Dictionary:
	var legal: Array[Dictionary] = []
	var rejected: Array[Dictionary] = []
	for candidate: Dictionary in candidates:
		var reason: StringName = &""
		if not SUPPORTED_PLAN_STEP_KINDS.has(StringName(candidate["plan_step_kind"])):
			reason = &"unsupported_plan_step_kind"
		elif bool(candidate["requires_organization"]) and character.organization_runtime_id <= 0:
			reason = &"organization_membership_required"
		if reason.is_empty():
			legal.append(candidate.duplicate(true))
		else:
			rejected.append({
				"reason_code": String(reason),
				"strategy_id": String(candidate["strategy_id"]),
			})
	return {"legal": legal, "rejected": rejected}
