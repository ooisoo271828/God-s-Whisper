extends SceneTree

## no_valid_plan 成因诊断：12月快照重放全部角色 plan()，统计 rejected_candidates 原因分布。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const CONFIG_SERVICE_SCRIPT := preload("res://src/sim/config/config_service.gd")
const PLANNER_SCRIPT := preload("res://src/sim/planning/character_strategy_planner.gd")
const PHASES_PER_MONTH: int = 6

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
	var planner: RefCounted = PLANNER_SCRIPT.new(catalog)

	var reject_by_reason: Dictionary = {}
	var no_valid_chars: int = 0
	var planned_chars: int = 0
	var alive: int = 0
	for chd in ws.characters.to_canonical_array():
		var c: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c == null or c.life_state != &"alive":
			continue
		alive += 1
		var decision: Variant = c.decision_state
		var issue: Variant = null
		for i in decision.issues:
			if i != null:
				issue = i
				break
		var pr: Dictionary = planner.plan(ws, c, issue, &"deep", ws.absolute_sim_tick, ws.absolute_sim_tick + 1)
		if bool(pr.get("planned", false)):
			planned_chars += 1
		else:
			no_valid_chars += 1
			var rc: String = String(pr.get("reason_code", ""))
			reject_by_reason[rc] = int(reject_by_reason.get(rc, 0)) + 1
			for rej: Dictionary in pr.get("rejected_candidates", []):
				var rk: String = String(rej.get("reason_code", "unknown"))
				reject_by_reason[rk] = int(reject_by_reason.get(rk, 0)) + 1

	print("REJECT_DIAG " + JSON.stringify({
		"alive": alive, "planned": planned_chars, "no_valid": no_valid_chars,
		"reject_by_reason": reject_by_reason,
	}))
	quit(0)
