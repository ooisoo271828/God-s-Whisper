extends SceneTree

## 研习评分竞争诊断（60 月）：
## 对每个活人复现规划评分链（provider → legality → scorer），
## 输出研习候选（strategy_systematic_study）的：是否进候选 / 是否合法 / 得分排名 / 输给谁 / 得分构成。
## 定位"研习为什么排不上"的动力学断点。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const CONFIG_SERVICE_SCRIPT := preload("res://src/sim/config/config_service.gd")
const PROVIDER_SCRIPT := preload("res://src/sim/planning/strategy_candidate_provider.gd")
const LEGALITY_SCRIPT := preload("res://src/sim/planning/strategy_legality_filter.gd")
const SCORER_SCRIPT := preload("res://src/sim/planning/strategy_domain_scorer.gd")
const PHASES_PER_MONTH: int = 6

const TIER_RANK: Dictionary = {
	&"emergency": 3, &"planned": 2, &"free": 1, &"low": 0,
}

func _tier_rank(tier: StringName) -> int:
	return int(TIER_RANK.get(tier, 0))

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var seed: int = 271828
	var months: int = 60
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			seed = int(arg.get_slice("=", 1))
		elif arg.begins_with("--months="):
			months = int(arg.get_slice("=", 1))
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(seed)
	if not errors.is_empty():
		print("PROBE_ERR ", " | ".join(errors))
		quit(1)
		return
	var controller: RefCounted = RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(&"instant") or not controller.run_continuously():
		print("PROBE_ERR controller_start_failed")
		quit(1)
		return
	for month: int in range(months):
		for phase: int in range(PHASES_PER_MONTH):
			if not controller.update(0.0):
				print("PROBE_ERR update_failed")
				quit(1)
				return
	controller.pause()
	var ws: Variant = session.get_world_state_reference()
	var catalog: ConfigCatalog = null
	var csres := CONFIG_SERVICE_SCRIPT.new().load_default_manifest()
	if csres.is_success():
		catalog = csres.catalog
	var provider: RefCounted = PROVIDER_SCRIPT.new(catalog)
	var legality: RefCounted = LEGALITY_SCRIPT.new(catalog)
	var scorer: RefCounted = SCORER_SCRIPT.new(catalog)

	var study_stats := {
		"in_candidates": 0, "legal": 0, "selected_top1": 0, "rank_1_3": 0,
		"candidate_total_avg": 0.0, "legal_avg": 0.0, "study_rank_sum": 0,
		"study_scored": 0, "win_over": {},
	}
	var issue_selected_counts: Dictionary = {}
	var detail: Array = []
	var alive: int = 0

	for chd in ws.characters.to_canonical_array():
		var c: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c == null or c.life_state != &"alive":
			continue
		alive += 1
		var decision: Variant = c.decision_state
		var selected: Variant = null
		var selected_tier: StringName = &""
		var tier_rank: int = -1
		for issue: Variant in decision.issues:
			if not issue.is_active():
				continue
			var tr := _tier_rank(StringName(issue.priority_tier))
			if tr > tier_rank:
				selected = issue
				selected_tier = issue.priority_tier
				tier_rank = tr
		var issue_type: String = "" if selected == null else String(selected.issue_type_id)
		issue_selected_counts[issue_type] = int(issue_selected_counts.get(issue_type, 0)) + 1
		if selected == null:
			continue
		var pc: Dictionary = provider.provide(ws, c, selected)
		var candidates: Array = pc.get("candidates", [])
		study_stats["candidate_total_avg"] += candidates.size()
		var study_in := false
		for cand: Dictionary in candidates:
			if String(cand.get("strategy_id", "")) == "strategy_systematic_study":
				study_in = true
				break
		if study_in:
			study_stats["in_candidates"] += 1
		var lr: Dictionary = legality.filter(ws, c, candidates)
		var legal: Array = lr.get("legal", [])
		study_stats["legal_avg"] += legal.size()
		var scored: Array = scorer.score(ws, c, legal)
		scored.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var sa: int = int(a.get("score", -999999))
			var sb: int = int(b.get("score", -999999))
			if sa != sb:
				return sa > sb
			return String(a.get("strategy_id", "")) < String(b.get("strategy_id", ""))
		)
		# 研习排名
		var study_rank: int = -1
		var study_score: int = 0
		var winner: String = ""
		for i: int in range(scored.size()):
			if String(scored[i].get("strategy_id", "")) == "strategy_systematic_study":
				study_rank = i
				study_score = int(scored[i].get("score", 0))
				if i == 0:
					study_stats["selected_top1"] += 1
				if i < 3:
					study_stats["rank_1_3"] += 1
			elif i == 0:
				winner = String(scored[i].get("strategy_id", ""))
		if study_rank >= 0:
			study_stats["study_scored"] += 1
			study_stats["study_rank_sum"] += study_rank
			study_stats["win_over"][winner] = int(study_stats["win_over"].get(winner, 0)) + 1
			detail.append({
				"id": String(c.definition_id), "issue": issue_type,
				"life_axis": String(c.decision_state.life_axis_definition_id),
				"rank": study_rank, "score": study_score,
				"winner": winner,
				"legal": legal.size(), "cand": candidates.size(),
			})
	detail.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["rank"]) < int(b["rank"])
	)
	if study_stats["study_scored"] > 0:
		study_stats["candidate_total_avg"] = snappedf(study_stats["candidate_total_avg"] / float(alive), 0.01)
		study_stats["legal_avg"] = snappedf(study_stats["legal_avg"] / float(alive), 0.01)
		study_stats["study_rank_avg"] = snappedf(float(study_stats["study_rank_sum"]) / float(study_stats["study_scored"]), 0.01)
	print("SCORE_DIAG " + JSON.stringify({
		"alive": alive,
		"issue_selected": issue_selected_counts,
		"study_stats": study_stats,
		"detail_top": detail.slice(0, 10),
	}))
	quit(0)
