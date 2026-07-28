class_name PlanningDepthResolver
extends RefCounted

const DEEP_REPLAN_PRESSURE_THRESHOLD: int = 100


func resolve(decision: Variant, selected_issue: Variant, month_index: int) -> Dictionary:
	if decision.replanning_pressure >= DEEP_REPLAN_PRESSURE_THRESHOLD:
		return {"depth": &"deep_replan", "reason_code": &"replanning_pressure_threshold"}
	if selected_issue == null:
		return {"depth": &"continue_existing", "reason_code": &"no_active_issue"}
	if (
		decision.last_selected_issue_runtime_id == selected_issue.runtime_id
		and decision.last_planned_issue_revision >= selected_issue.revision
	):
		return {"depth": &"continue_existing", "reason_code": &"selected_issue_unchanged"}
	match selected_issue.required_planning_depth:
		&"deep_replan":
			return {"depth": &"deep_replan", "reason_code": &"issue_requires_deep_replan"}
		&"local_repair":
			return {"depth": &"local_repair", "reason_code": &"issue_requires_local_repair"}
	return {"depth": &"continue_existing", "reason_code": &"issue_allows_continuation"}
