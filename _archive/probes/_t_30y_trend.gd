extends SceneTree

## 30 年长窗口趋势探针（seed 271828，360 月）：
## 每 60 月（5 年）打一个快照：存活 / mastered_ge4 / 境界分布 / 突破门口 / 累计研习·抄书 / no_valid_plan。
## 输出 TREND 一行 JSON（snapshots 数组），用于观察 mastered/突破真实趋势。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")
const CONFIG_SERVICE_SCRIPT := preload("res://src/sim/config/config_service.gd")
const PHASES_PER_MONTH: int = 6
const SNAPSHOT_EVERY_MONTHS: int = 60

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var seed: int = 271828
	var months: int = 360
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
	var catalog: ConfigCatalog = null
	var csres := CONFIG_SERVICE_SCRIPT.new().load_default_manifest()
	if csres.is_success():
		catalog = csres.catalog
	var stage_books: RefCounted = STAGE_BOOK_SCRIPT.new(catalog)

	var snapshots: Array = []
	for month: int in range(1, months + 1):
		for phase: int in range(PHASES_PER_MONTH):
			if not controller.update(0.0):
				print("PROBE_ERR update_failed_at_%d" % (month * PHASES_PER_MONTH + phase))
				quit(1)
				return
		if month % SNAPSHOT_EVERY_MONTHS == 0:
			snapshots.append(_snapshot(session, stage_books, month))
			print("TREND_PROGRESS month=%d snapshots=%d" % [month, snapshots.size()])
	controller.pause()
	print("TREND " + JSON.stringify({
		"seed": seed, "months": months, "snapshots": snapshots,
	}))
	quit(0)

func _snapshot(session: Variant, stage_books: RefCounted, month: int) -> Dictionary:
	var ws: Variant = session.get_world_state_reference()
	var realm_dist: Dictionary = {}
	var substage_dist: Dictionary = {}
	var at_realm_gate: int = 0
	var owns_pill_at_gate: int = 0
	var owns_core_at_gate: int = 0
	var mastered_ge4: int = 0
	var progress_max: int = 0
	var total_alive: int = 0
	var job_cum: Dictionary = {}
	var no_valid_plan: int = 0
	var no_valid_total: int = 0
	for chd in ws.characters.to_canonical_array():
		var c: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c == null or c.life_state != &"alive":
			continue
		total_alive += 1
		var realm: String = String(c.realm_definition_id)
		realm_dist[realm] = int(realm_dist.get(realm, 0)) + 1
		var cult: Variant = c.cultivation_state
		var sub: int = int(cult.substage_index)
		substage_dist[sub] = int(substage_dist.get(sub, 0)) + 1
		var prog: int = int(cult.progress_to_next_realm)
		progress_max = maxi(progress_max, prog)
		var owns_pill: bool = false
		var owns_core: bool = false
		for item in ws.items.get_items_owned_by(c.runtime_id):
			if item.definition_id == &"item_breakthrough_pill":
				owns_pill = true
			elif item.definition_id == &"item_realm_core":
				owns_core = true
		var at_gate: bool = (sub == 3 and prog >= 8000)
		if at_gate:
			at_realm_gate += 1
			if owns_pill:
				owns_pill_at_gate += 1
			if owns_core:
				owns_core_at_gate += 1
		var st: Dictionary = stage_books.progress(c)
		if int(st.get("mastered_count", 0)) >= 4:
			mastered_ge4 += 1
		# 累计成功任务（角色历史，含研习/抄书）
		var decision: Variant = c.decision_state
		if decision != null:
			for job in decision.jobs:
				if job.status != &"succeeded":
					continue
				var jt: String = String(job.job_type)
				job_cum[jt] = int(job_cum.get(jt, 0)) + 1
			var expl: Dictionary = decision.last_decision_explanation
			if not expl.is_empty():
				no_valid_total += 1
				if String(expl.get("selected_issue_type_id", "")) == "issue_no_valid_plan":
					no_valid_plan += 1
	return {
		"month": month, "alive": total_alive,
		"realm_dist": realm_dist, "substage_dist": substage_dist,
		"at_realm_gate": at_realm_gate,
		"owns_pill_at_gate": owns_pill_at_gate,
		"owns_core_at_gate": owns_core_at_gate,
		"mastered_ge4": mastered_ge4,
		"progress_max": progress_max,
		"no_valid_plan": no_valid_plan, "no_valid_total": no_valid_total,
		"job_cum": job_cum,
	}
