class_name StrategyCandidateProvider
extends RefCounted

# 特殊议题类型：这些策略仅在“对应议题被选中”时作为“反应式”候选出现。
# 2026-08-12 缺陷#6：issue_plunder_pursuit 已移除——move_hunt 常备化
# （有活跃追猎议题即进池，不依赖议题被选中；合法性闸 _has_hunt_target 保证无议题不排）。
const SPECIAL_ISSUE_TYPES: Array[StringName] = [
	&"issue_injury_recovery", &"issue_resource_bottleneck",
	&"issue_wilderness_challenge", &"issue_study_technique",
	&"issue_seek_organization",
]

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
		if not row.has("goal_type_id") or not row.has("category"):
			continue
		_goal_category_by_type[StringName(row["goal_type_id"])] = StringName(row["category"])


# 生成候选行为清单。
# 设计原则（2026-08-07 综合修复）：
#   1) 候选池是“常备组合”，不绑定单一选中议题的类别：
#      - goal_category == "any"：人人随时可考量的普适选项（如外出补给、踏查、交流）。
#      - goal_category == "cultivation"：人人自我提升的常备选项。
#      - 人物当前活跃目标类别：其专属发展方向的选项。
#   2) 特殊议题（受伤/资源瓶颈/野外挑战/追猎）仍作为“反应式”候选，仅当该议题被选中时进入。
#   3) 选中议题关联的目标类别仅用于“相关性加权”（在评分阶段加成），不再作为硬性过滤。
# 这样获取类行为（外出搞资源/功法/装备）成为人人常备选项，而非仅在稀缺时才可能出现的被动反应，
# 从而让 修炼 / 获取 / 社交 三类行为有机会接近 1:1:1 的合理分布。
func provide(world_state: WorldState, character: Variant, selected_issue: Variant) -> Dictionary:
	if selected_issue == null:
		return {"candidates": [], "errors": ["未选中议题，无法生成候选行为清单。"], "goal": null}

	var decision: Variant = character.decision_state
	# 常备可选项类别：普适(any) + 修炼(人人自我提升) + 人物当前活跃目标类别。
	var standing_categories: Dictionary = {}
	standing_categories[&"any"] = true
	standing_categories[&"cultivation"] = true
	for goal: Variant in decision.long_term_goals:
		if goal.status == &"primary_active" or goal.status == &"secondary_active":
			var cat: StringName = _goal_category_by_type.get(goal.goal_type_definition_id, &"")
			if not cat.is_empty():
				standing_categories[cat] = true

	# 选中议题关联的目标类别（用于相关性加权，非硬门控）。
	var selected_goal: Variant = _select_goal(decision, selected_issue)
	var selected_category: StringName = &"" if selected_goal == null else _goal_category_by_type.get(selected_goal.goal_type_definition_id, &"")
	var selected_issue_type: StringName = selected_issue.issue_type_id

	var candidates: Array[Dictionary] = []
	for row: Dictionary in _strategy_rows:
		var configured_issue_type := StringName(row["issue_type_id"])
		if configured_issue_type in SPECIAL_ISSUE_TYPES:
			if configured_issue_type != selected_issue_type:
				continue
			if configured_issue_type == &"issue_resource_bottleneck" and not _resource_candidate_applies(world_state, character, StringName(row["plan_step_kind"])):
				continue
			var special_cand: Dictionary = row.duplicate(true)
			# 特殊议题策略是"对选中议题的直接回应"，必须获得议题聚焦加成（2=直接响应，评分器给专属加成），
			# 否则会与常备策略同分竞技而被修炼/组织/社交策略碾压（挑战链断裂根因，2026-08-08）。
			special_cand["issue_relevance"] = 2
			special_cand["related_goal_runtime_id"] = selected_goal.runtime_id if selected_goal != null else 0
			special_cand["source_issue_runtime_id"] = selected_issue.runtime_id
			candidates.append(special_cand)
			continue
		var cat := StringName(row["goal_category"])
		if not standing_categories.get(cat, false):
			continue
		var cand: Dictionary = row.duplicate(true)
		cand["issue_relevance"] = 1 if cat == selected_category else 0
		cand["related_goal_runtime_id"] = selected_goal.runtime_id if selected_goal != null else 0
		cand["source_issue_runtime_id"] = selected_issue.runtime_id
		candidates.append(cand)
	return {"candidates": candidates, "errors": [], "goal": selected_goal}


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
