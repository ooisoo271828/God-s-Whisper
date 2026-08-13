class_name CharacterStrategyPlanner
extends RefCounted

const PROVIDER_SCRIPT := preload("res://src/sim/planning/strategy_candidate_provider.gd")
const FILTER_SCRIPT := preload("res://src/sim/planning/strategy_legality_filter.gd")
const SCORER_SCRIPT := preload("res://src/sim/planning/strategy_domain_scorer.gd")
const SELECTOR_SCRIPT := preload("res://src/sim/planning/strategy_selector.gd")
const BUILDER_SCRIPT := preload("res://src/sim/planning/rolling_plan_builder.gd")
const SLOT_GAP_EVALUATOR_SCRIPT := preload("res://src/sim/planning/slot_gap_evaluator.gd")

var _provider: RefCounted
var _filter: RefCounted
var _scorer: RefCounted
var _selector := SELECTOR_SCRIPT.new()
var _builder := BUILDER_SCRIPT.new()
var _gap_evaluator: RefCounted

# W10：no_valid 兜底——按 gap 最大槽映射的常备策略（杜绝空转，对齐 F3-3）。
# 槽 → 常备策略（strategy_id / bottleneck_id / plan_step_kind 取自 planning_strategies.csv）。
const _GAP_FALLBACK_STRATEGY: Dictionary = {
	"g1": {"strategy_id": &"strategy_steady_cultivation", "bottleneck_id": &"bottleneck_cultivation_progress", "plan_step_kind": &"cultivate"},
	"g2": {"strategy_id": &"strategy_recover_health", "bottleneck_id": &"bottleneck_injury", "plan_step_kind": &"recover"},
	"g3": {"strategy_id": &"strategy_systematic_study", "bottleneck_id": &"bottleneck_knowledge_gap", "plan_step_kind": &"study"},
	"g4": {"strategy_id": &"strategy_cautious_exploration", "bottleneck_id": &"bottleneck_unknown_world", "plan_step_kind": &"move_explore"},
	"g5": {"strategy_id": &"strategy_routine_organization_support", "bottleneck_id": &"bottleneck_organization_capacity", "plan_step_kind": &"study"},
	"g6": {"strategy_id": &"strategy_seek_companionship", "bottleneck_id": &"bottleneck_social_connection", "plan_step_kind": &"socialize"},
	"g7": {"strategy_id": &"strategy_use_lifespan_pill", "bottleneck_id": &"bottleneck_lifespan_extension", "plan_step_kind": &"use_lifespan_pill"},
	"g8": {"strategy_id": &"strategy_study_technique", "bottleneck_id": &"bottleneck_technique_learning", "plan_step_kind": &"study_technique"},
}


func _init(catalog: ConfigCatalog) -> void:
	_provider = PROVIDER_SCRIPT.new(catalog)
	_filter = FILTER_SCRIPT.new(catalog)
	_scorer = SCORER_SCRIPT.new(catalog)
	_gap_evaluator = SLOT_GAP_EVALUATOR_SCRIPT.new(catalog)


func plan(
	world_state: WorldState,
	character: Variant,
	selected_issue: Variant,
	planning_depth: StringName,
	period_start_sim_tick: int,
	period_end_sim_tick: int
) -> Dictionary:
	if selected_issue == null:
		return {"errors": [], "planned": false, "reason_code": &"no_selected_issue"}
	var provided: Dictionary = _provider.provide(world_state, character, selected_issue)
	var errors: Array[String] = []
	errors.append_array(provided.get("errors", []))
	if not errors.is_empty():
		return {"errors": errors, "planned": false, "reason_code": &"candidate_generation_failed"}
	var filtered: Dictionary = _filter.filter(world_state, character, provided["candidates"])
	var scored: Array[Dictionary] = _scorer.score(world_state, character, filtered["legal"])
	var selected: Dictionary = _selector.select(scored)
	if selected.is_empty():
		if selected_issue.issue_type_id == &"issue_no_valid_plan":
			return _fallback_for_no_valid_plan(world_state, character, selected_issue, planning_depth, period_start_sim_tick, period_end_sim_tick)
		return {
			"candidates": _candidate_explanations(scored),
			"errors": [],
			"planned": false,
			"reason_code": &"no_legal_strategy",
			"rejected_candidates": filtered["rejected"],
		}
	var build_result: Dictionary = _builder.build(
		world_state, character, selected_issue, selected, period_start_sim_tick, period_end_sim_tick
	)
	_close_completed_planning_issue(character.decision_state, selected_issue)
	return {
		"bottleneck_definition_id": String(selected["bottleneck_id"]),
		"build_result": build_result,
		"candidates": _candidate_explanations(scored),
		"errors": [],
		"plan_step_kind": String(selected["plan_step_kind"]),
		"planned": true,
		"planning_depth": String(planning_depth),
		"reason_code": &"strategy_selected",
		"rejected_candidates": filtered["rejected"],
		"selected_score": int(selected["score"]),
		"selected_score_factors": selected["score_factors"].duplicate(true),
		"selected_strategy_display_name": String(selected["display_name"]),
		"selected_strategy_id": String(selected["strategy_id"]),
	}


func _candidate_explanations(candidates: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for candidate: Dictionary in candidates:
		result.append({
			"display_name": String(candidate["display_name"]),
			"score": int(candidate["score"]),
			"score_factors": candidate["score_factors"].duplicate(true),
			"strategy_id": String(candidate["strategy_id"]),
		})
	return result


func _close_completed_planning_issue(decision: Variant, issue: Variant) -> void:
	if issue.issue_type_id == &"issue_no_valid_plan":
		issue.status = &"resolved"
		issue.close_reason_code = &"plan_created"
	elif issue.issue_type_id == &"issue_life_review_due":
		issue.status = &"resolved"
		issue.close_reason_code = &"life_review_completed"
		decision.next_life_review_year_index += 10


# W10：当 issue_no_valid_plan 深度重规划仍无合法候选时，兜底产出"当前最低需求行为"计划，
# 杜绝决策空转（角色冻结在规划态、整月零作业）。映射规则：取 6+1 槽 gap 最大且可调度者，
# 构造常备候选直接走滚动计划构建器；议题以 plan_created 关闭（upsert 下一月自动重开，不丢议题）。
func _fallback_for_no_valid_plan(
	world_state: WorldState,
	character: Variant,
	selected_issue: Variant,
	planning_depth: StringName,
	period_start_sim_tick: int,
	period_end_sim_tick: int
) -> Dictionary:
	var gaps: Dictionary = _gap_evaluator.all_gaps(world_state, character)
	# 按 gap 降序排（确定性：gap 相等时按槽名升序做次级键）；剔除不可调度槽后再取首个。
	var slots := ["g1", "g2", "g3", "g4", "g5", "g6", "g7", "g8"]
	slots.sort_custom(func(a: String, b: String) -> bool:
		var ga := float(gaps.get(a, 0.0))
		var gb := float(gaps.get(b, 0.0))
		if ga != gb:
			return ga > gb
		return a < b
	)
	var chosen := "g1"
	for slot: String in slots:
		if _gap_slot_dispatchable(world_state, character, slot, gaps):
			chosen = slot
			break
	var spec: Dictionary = _GAP_FALLBACK_STRATEGY[chosen]
	var candidate := {
		"bottleneck_id": spec["bottleneck_id"],
		"strategy_id": spec["strategy_id"],
		"plan_step_kind": spec["plan_step_kind"],
		"display_name": String(spec["strategy_id"]),
		"related_goal_runtime_id": int(selected_issue.related_goal_runtime_id),
		"score": 0,
		"continuity_bonus": 0,
		"score_factors": {},
	}
	var build_result: Dictionary = _builder.build(
		world_state, character, selected_issue, candidate, period_start_sim_tick, period_end_sim_tick
	)
	_close_completed_planning_issue(character.decision_state, selected_issue)
	return {
		"bottleneck_definition_id": String(spec["bottleneck_id"]),
		"build_result": build_result,
		"candidates": [],
		"errors": [],
		"plan_step_kind": String(spec["plan_step_kind"]),
		"planned": true,
		"planning_depth": String(planning_depth),
		"reason_code": &"no_valid_fallback",
		"rejected_candidates": [],
		"selected_score": 0,
		"selected_score_factors": {},
		"selected_strategy_display_name": String(spec["strategy_id"]),
		"selected_strategy_id": String(spec["strategy_id"]),
	}


# W10：判定某 gap 槽能否映射为可调度常备计划（避免构建出必然派不出工的计划）。
# g7（寿元丹）需持有丹且 CD 好（gap_g7>0 已隐含此判据）；g5（宗门事务）需已入宗门。
func _gap_slot_dispatchable(world_state: WorldState, character: Variant, slot: String, gaps: Dictionary) -> bool:
	match slot:
		"g7":
			return float(gaps.get("g7", 0.0)) > 0.0
		"g5":
			return int(character.organization_runtime_id) > 0
		_:
			return true
