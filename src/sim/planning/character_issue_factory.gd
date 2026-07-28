class_name CharacterIssueFactory
extends RefCounted

const ISSUE_STATE_SCRIPT := preload("res://src/sim/state/characters/character_issue_state.gd")


func upsert_issue(world_state: WorldState, character: Variant, stimulus: Variant) -> Dictionary:
	var errors := _validate_stimulus(stimulus)
	if not errors.is_empty():
		return {"created": false, "errors": errors, "issue": null, "updated": false}
	var decision: Variant = character.decision_state
	var merge_key := build_merge_key(stimulus)
	var existing: Variant = _find_issue(decision.issues, merge_key)
	if existing != null:
		var updated := _merge(existing, stimulus, world_state.absolute_sim_tick)
		if updated:
			decision.decision_state_version += 1
		return {"created": false, "errors": [] as Array[String], "issue": existing, "updated": updated}
	var issue := ISSUE_STATE_SCRIPT.new()
	issue.runtime_id = world_state.allocate_runtime_id()
	issue.merge_key = merge_key
	issue.issue_type_id = stimulus.issue_type_id
	issue.category = stimulus.category
	issue.source_kind = stimulus.source_kind
	issue.source_runtime_id = stimulus.source_runtime_id
	issue.subject_kind = stimulus.subject_kind
	issue.subject_runtime_id = stimulus.subject_runtime_id
	issue.related_goal_runtime_id = stimulus.related_goal_runtime_id
	issue.related_commitment_runtime_id = stimulus.related_commitment_runtime_id
	issue.priority_tier = stimulus.priority_tier
	issue.first_seen_sim_tick = world_state.absolute_sim_tick
	issue.last_seen_sim_tick = world_state.absolute_sim_tick
	issue.deadline_sim_tick = stimulus.deadline_sim_tick
	issue.required_planning_depth = stimulus.required_planning_depth
	issue.replanning_pressure_delta = stimulus.replanning_pressure_delta
	issue.evidence = stimulus.evidence.duplicate(true)
	issue.last_reason_code = stimulus.reason_code
	if stimulus.source_event_id > 0:
		issue.source_event_ids.append(stimulus.source_event_id)
	decision.issues.append(issue)
	decision.decision_state_version += 1
	return {"created": true, "errors": [] as Array[String], "issue": issue, "updated": true}


static func build_merge_key(stimulus: Variant) -> String:
	return "%s|%s:%d|goal:%d|commitment:%d" % [
		stimulus.issue_type_id,
		stimulus.subject_kind,
		stimulus.subject_runtime_id,
		stimulus.related_goal_runtime_id,
		stimulus.related_commitment_runtime_id,
	]


func _find_issue(issues: Array, merge_key: String) -> Variant:
	var latest_closed: Variant = null
	for issue: Variant in issues:
		if issue.merge_key != merge_key:
			continue
		if issue.is_active():
			return issue
		if latest_closed == null or issue.runtime_id > latest_closed.runtime_id:
			latest_closed = issue
	return latest_closed


func _merge(issue: Variant, stimulus: Variant, sim_tick: int) -> bool:
	var was_closed: bool = not issue.is_active()
	issue.occurrence_count += 1
	issue.last_seen_sim_tick = sim_tick
	if stimulus.source_event_id > 0 and not issue.source_event_ids.has(stimulus.source_event_id):
		issue.source_event_ids.append(stimulus.source_event_id)
	var evidence_changed: bool = issue.evidence != stimulus.evidence
	var materially_changed: bool = (
		was_closed
		or issue.priority_tier != stimulus.priority_tier
		or issue.deadline_sim_tick != stimulus.deadline_sim_tick
		or issue.required_planning_depth != stimulus.required_planning_depth
		or issue.replanning_pressure_delta != stimulus.replanning_pressure_delta
		or issue.last_reason_code != stimulus.reason_code
		or evidence_changed
	)
	if materially_changed:
		issue.priority_tier = stimulus.priority_tier
		issue.deadline_sim_tick = stimulus.deadline_sim_tick
		issue.required_planning_depth = stimulus.required_planning_depth
		issue.replanning_pressure_delta = stimulus.replanning_pressure_delta
		issue.evidence = stimulus.evidence.duplicate(true)
		issue.last_reason_code = stimulus.reason_code
		issue.revision += 1
		issue.status = &"new"
		issue.close_reason_code = &""
	return materially_changed


func _validate_stimulus(stimulus: Variant) -> Array[String]:
	var errors: Array[String] = []
	if stimulus == null or stimulus.issue_type_id.is_empty() or stimulus.category.is_empty():
		errors.append("议题刺激必须有类型和类别。")
		return errors
	if stimulus.subject_runtime_id <= 0:
		errors.append("议题刺激必须指向正运行ID主题。")
	if not ISSUE_STATE_SCRIPT.ALLOWED_PRIORITIES.has(stimulus.priority_tier):
		errors.append("议题刺激优先级非法：%s。" % stimulus.priority_tier)
	if not ISSUE_STATE_SCRIPT.ALLOWED_PLANNING_DEPTHS.has(stimulus.required_planning_depth):
		errors.append("议题刺激规划深度非法：%s。" % stimulus.required_planning_depth)
	if stimulus.deadline_sim_tick < -1 or stimulus.replanning_pressure_delta < 0:
		errors.append("议题刺激期限或压力增量非法。")
	return errors
