class_name CharacterStrategyPlanner
extends RefCounted

const PROVIDER_SCRIPT := preload("res://src/sim/planning/strategy_candidate_provider.gd")
const FILTER_SCRIPT := preload("res://src/sim/planning/strategy_legality_filter.gd")
const SCORER_SCRIPT := preload("res://src/sim/planning/strategy_domain_scorer.gd")
const SELECTOR_SCRIPT := preload("res://src/sim/planning/strategy_selector.gd")
const BUILDER_SCRIPT := preload("res://src/sim/planning/rolling_plan_builder.gd")

var _provider: RefCounted
var _filter: RefCounted
var _scorer := SCORER_SCRIPT.new()
var _selector := SELECTOR_SCRIPT.new()
var _builder := BUILDER_SCRIPT.new()


func _init(catalog: ConfigCatalog) -> void:
	_provider = PROVIDER_SCRIPT.new(catalog)
	_filter = FILTER_SCRIPT.new(catalog)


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
