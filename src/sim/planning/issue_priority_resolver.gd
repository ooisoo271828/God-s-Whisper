class_name IssuePriorityResolver
extends RefCounted

const PRIORITY_RANK := {
	&"free": 100,
	&"planned": 200,
	&"critical_timed": 300,
	&"emergency": 400,
}


func select_highest(issues: Array) -> Variant:
	var selected: Variant = null
	for issue: Variant in issues:
		if not issue.is_active():
			continue
		if selected == null or _comes_before(issue, selected):
			selected = issue
	return selected


func _comes_before(left: Variant, right: Variant) -> bool:
	var left_rank := int(PRIORITY_RANK.get(left.priority_tier, 0))
	var right_rank := int(PRIORITY_RANK.get(right.priority_tier, 0))
	if left_rank != right_rank:
		return left_rank > right_rank
	var left_deadline: int = 9223372036854775807 if left.deadline_sim_tick < 0 else left.deadline_sim_tick
	var right_deadline: int = 9223372036854775807 if right.deadline_sim_tick < 0 else right.deadline_sim_tick
	if left_deadline != right_deadline:
		return left_deadline < right_deadline
	if left.first_seen_sim_tick != right.first_seen_sim_tick:
		return left.first_seen_sim_tick < right.first_seen_sim_tick
	return left.runtime_id < right.runtime_id
