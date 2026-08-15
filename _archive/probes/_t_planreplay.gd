extends SceneTree

## 研习排产失败定位：快照重放真实 plan() 管线，打印候选榜，看 study_technique 排名与分数因子。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const CONFIG_SERVICE_SCRIPT := preload("res://src/sim/config/config_service.gd")
const PLANNER_SCRIPT := preload("res://src/sim/planning/character_strategy_planner.gd")
const PHASES_PER_MONTH: int = 6

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var seed: int = 271828
	var months: int = 12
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
	var planner: RefCounted = PLANNER_SCRIPT.new(catalog)

	var shown: int = 0
	for chd in ws.characters.to_canonical_array():
		var c: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c == null or c.life_state != &"alive":
			continue
		var decision: Variant = c.decision_state
		var issue: Variant = null
		for i in decision.issues:
			if i != null:
				issue = i
				break
		var pr: Dictionary = planner.plan(ws, c, issue, &"deep", ws.absolute_sim_tick, ws.absolute_sim_tick + 1)
		var candidates: Array = pr.get("candidates", [])
		# 找出 study_technique 的位置与分数
		var study_rank: int = -1
		var study_info: Dictionary = {}
		for idx: int in candidates.size():
			if String(candidates[idx]["strategy_id"]) == "strategy_study_technique":
				study_rank = idx
				study_info = candidates[idx]
		var rejected_study: String = ""
		for rej: Dictionary in pr.get("rejected_candidates", []):
			if String(rej.get("strategy_id", "")) == "strategy_study_technique":
				rejected_study = String(rej.get("reason_code", ""))
				break
		if study_rank >= 0 or not rejected_study.is_empty():
			shown += 1
			var top: Array = []
			for idx: int in range(mini(6, candidates.size())):
				var cd: Dictionary = candidates[idx]
				top.append({"id": String(cd["strategy_id"]).trim_prefix("strategy_"), "score": int(cd["score"])})
			print("SNAP " + JSON.stringify({
				"char": int(c.runtime_id), "realm": String(c.realm_definition_id),
				"sub": int(c.cultivation_state.substage_index), "prog": int(c.cultivation_state.progress_to_next_realm),
				"axis": String(decision.life_axis_definition_id),
				"study_rank": study_rank, "study_score": int(study_info.get("score", -999)),
				"study_factors": study_info.get("score_factors", {}),
				"study_rejected": rejected_study,
				"top6": top,
			}))
		if shown >= 12:
			break
	print("PLANREPLAY_DONE shown=%d" % shown)
	quit(0)
