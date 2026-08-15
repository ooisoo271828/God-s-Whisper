extends SceneTree

## 权重联调基准探针：60月行为三柱分布 + 议题选中分布 + 策略入选分布 + gap 均值。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const CONFIG_SERVICE_SCRIPT := preload("res://src/sim/config/config_service.gd")
const GAP_SCRIPT := preload("res://src/sim/planning/slot_gap_evaluator.gd")
const PHASES_PER_MONTH: int = 6

const CULTIVATION_TYPES := [&"cultivate", &"study_technique", &"write_technique", &"substage_breakthrough", &"realm_breakthrough", &"use_lifespan_pill"]
const ACQUISITION_TYPES := [&"gather_resource", &"wilderness_challenge", &"pickup_item"]
const SOCIAL_TYPES := [&"socialize", &"information", &"mentor", &"routine", &"organization_management", &"organization_task_pickup", &"organization_task_deliver"]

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
	var gaps: RefCounted = GAP_SCRIPT.new(catalog)

	# 1) 行为三柱 + 移动
	var job_by_type: Dictionary = {}
	var pillar: Dictionary = {"cultivation": 0, "acquisition": 0, "social": 0, "move": 0, "other": 0}
	var total_jobs: int = 0
	# 2) 议题选中分布
	var issue_selected: Dictionary = {}
	var issue_total: int = 0
	# 3) 策略入选分布
	var strategy_selected: Dictionary = {}
	var strategy_total: int = 0
	# 4) gap 均值
	var gap_sums: Dictionary = {}
	var gap_chars: int = 0
	var alive: int = 0

	for chd in ws.characters.to_canonical_array():
		var c: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c == null or c.life_state != &"alive":
			continue
		alive += 1
		var decision: Variant = c.decision_state
		for job in decision.jobs:
			if job.status not in [&"succeeded"]:
				continue
			total_jobs += 1
			var jt: StringName = job.job_type
			job_by_type[String(jt)] = int(job_by_type.get(String(jt), 0)) + 1
			if jt == &"move":
				pillar["move"] = int(pillar["move"]) + 1
			elif jt in CULTIVATION_TYPES:
				pillar["cultivation"] = int(pillar["cultivation"]) + 1
			elif jt in ACQUISITION_TYPES:
				pillar["acquisition"] = int(pillar["acquisition"]) + 1
			elif jt in SOCIAL_TYPES:
				pillar["social"] = int(pillar["social"]) + 1
			else:
				pillar["other"] = int(pillar["other"]) + 1
		var expl: Dictionary = decision.last_decision_explanation
		if not expl.is_empty():
			var sit: String = String(expl.get("selected_issue_type_id", ""))
			if not sit.is_empty():
				issue_selected[sit] = int(issue_selected.get(sit, 0)) + 1
				issue_total += 1
			var sp: Dictionary = expl.get("strategy_planning", {})
			var sid: String = String(sp.get("selected_strategy_id", ""))
			if not sid.is_empty():
				strategy_selected[sid] = int(strategy_selected.get(sid, 0)) + 1
				strategy_total += 1
		var g: Dictionary = gaps.all_gaps(ws, c)
		for slot: Variant in g:
			gap_sums[String(slot)] = float(gap_sums.get(String(slot), 0.0)) + float(g[slot])
		gap_chars += 1

	var gap_avg: Dictionary = {}
	for slot: Variant in gap_sums:
		gap_avg[String(slot)] = snappedf(float(gap_sums[slot]) / float(maxi(gap_chars, 1)), 0.001)

	print("TUNE_BASE " + JSON.stringify({
		"seed": seed, "months": months, "alive": alive,
		"total_succeeded_jobs": total_jobs,
		"pillar": pillar,
		"job_by_type": job_by_type,
		"issue_selected": issue_selected, "issue_total": issue_total,
		"strategy_selected": strategy_selected, "strategy_total": strategy_total,
		"gap_avg": gap_avg,
	}))
	quit(0)
