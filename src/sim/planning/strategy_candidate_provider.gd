class_name StrategyCandidateProvider
extends RefCounted

var _strategy_rows: Array[Dictionary] = []
var _goal_category_by_type: Dictionary = {}


func _init(catalog: ConfigCatalog) -> void:
	if catalog == null:
		return
	_strategy_rows = catalog.get_csv_rows(&"planning_strategies")
	_strategy_rows.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return int(left["sort_order"]) < int(right["sort_order"])
	)
	for row: Dictionary in catalog.get_csv_rows(&"long_term_goal_types"):
		_goal_category_by_type[StringName(row["goal_type_id"])] = StringName(row["category"])


func provide(world_state: WorldState, character: Variant, selected_issue: Variant) -> Dictionary:
	var goal: Variant = _select_goal(character.decision_state, selected_issue)
	if goal == null:
		return {"candidates": [], "errors": ["人物%d没有可用于策略生成的活跃目标。" % character.runtime_id], "goal": null}
	var goal_category: StringName = _goal_category_by_type.get(goal.goal_type_definition_id, &"")
	if goal_category.is_empty():
		return {"candidates": [], "errors": ["长期目标类型%s没有合法领域类别。" % goal.goal_type_definition_id], "goal": goal}
	var candidates: Array[Dictionary] = []
	var selected_issue_type: StringName = selected_issue.issue_type_id
	for row: Dictionary in _strategy_rows:
		var configured_issue_type := StringName(row["issue_type_id"])
		if selected_issue_type in [&"issue_injury_recovery", &"issue_resource_bottleneck", &"issue_wilderness_challenge", &"issue_plunder_pursuit"]:
			if configured_issue_type != selected_issue_type:
				continue
		elif not configured_issue_type.is_empty() or StringName(row["goal_category"]) != goal_category:
			continue
		var candidate: Dictionary = row.duplicate(true)
		if selected_issue_type == &"issue_resource_bottleneck" and not _resource_candidate_applies(world_state, character, StringName(candidate["plan_step_kind"])):
			continue
		candidate["related_goal_runtime_id"] = goal.runtime_id
		candidate["source_issue_runtime_id"] = selected_issue.runtime_id
		candidates.append(candidate)
	return {"candidates": candidates, "errors": [], "goal": goal}


func _resource_candidate_applies(world_state: WorldState, character: Variant, step_kind: StringName) -> bool:
	var current_location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	var at_resource_site: bool = current_location != null and current_location.location_type == &"resource_site"
	var knows_resource_site := false
	for location_runtime_id: int in character.decision_state.cognition.known_location_runtime_ids:
		var location: Variant = world_state.map_state.get_location(location_runtime_id)
		if location != null and location.location_type == &"resource_site":
			knows_resource_site = true
			break
	match step_kind:
		&"gather_resource": return at_resource_site
		&"move_resource": return not at_resource_site and knows_resource_site
		&"move_explore": return not at_resource_site and not knows_resource_site
	return false


func _select_goal(decision: Variant, selected_issue: Variant) -> Variant:
	var goal_runtime_id: int = selected_issue.related_goal_runtime_id
	if goal_runtime_id <= 0:
		goal_runtime_id = decision.primary_active_goal_runtime_id
	for goal: Variant in decision.long_term_goals:
		if goal.runtime_id == goal_runtime_id:
			return goal
	return null
