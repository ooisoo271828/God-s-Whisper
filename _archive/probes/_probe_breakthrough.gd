extends SceneTree

## 突破经济诊断探针：跑 N 月，逐人物输出突破链各闸门状态，定位 0 突破的根因。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")
const CONFIG_SERVICE_SCRIPT := preload("res://src/sim/config/config_service.gd")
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
				print("PROBE_ERR update_failed_at_%d" % (month * PHASES_PER_MONTH + phase))
				quit(1)
				return
	controller.pause()
	var ws: Variant = session.get_world_state_reference()
	var catalog: ConfigCatalog = null
	var csres := CONFIG_SERVICE_SCRIPT.new().load_default_manifest()
	if csres.is_success():
		catalog = csres.catalog
	var stage_books: RefCounted = STAGE_BOOK_SCRIPT.new(catalog)

	# 世界层：突破丹 / 境界核心 存量 + 阶段书可达性
	var pill_total: int = 0
	var pill_owned: int = 0
	var core_total: int = 0
	var core_owned: int = 0
	var book_total: int = 0
	var book_accessible: int = 0
	var alive_locations: Dictionary = {}
	for chd in ws.characters.to_canonical_array():
		var c2: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c2 != null and c2.life_state == &"alive":
			alive_locations[int(c2.location_runtime_id)] = true
	for it in ws.items.to_canonical_array():
		var did: StringName = StringName(it.get("definition_id", &""))
		if did == &"item_breakthrough_pill":
			pill_total += 1
			if int(it.get("owner_character_runtime_id", 0)) > 0:
				pill_owned += 1
		elif did == &"item_realm_core":
			core_total += 1
			if int(it.get("owner_character_runtime_id", 0)) > 0:
				core_owned += 1
		elif String(String(did)).begins_with("item_book_b2_"):
			book_total += 1
			if int(it.get("owner_character_runtime_id", 0)) > 0 or alive_locations.has(int(it.get("location_runtime_id", 0))):
				book_accessible += 1

	# 人物层：逐人突破链闸门
	var realm_dist: Dictionary = {}
	var substage_dist: Dictionary = {}
	var at_realm_gate: int = 0          # substage==3 且 progress>=8000
	var owns_pill_at_gate: int = 0
	var owns_core_at_gate: int = 0
	var health_lt60: int = 0
	var mastered_ge4: int = 0          # 当前阶段已掌握>=4
	var progress_max: int = 0
	var progress_ge_substage: int = 0  # 至少达到某 substage 需求
	var total_alive: int = 0
	var fetal_alive: int = 0
	for chd in ws.characters.to_canonical_array():
		var c: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c == null or c.life_state != &"alive":
			continue
		total_alive += 1
		var realm: String = String(c.realm_definition_id)
		realm_dist[realm] = int(realm_dist.get(realm, 0)) + 1
		if realm == "realm_fetal_breath":
			fetal_alive += 1
		var cult: Variant = c.cultivation_state
		var sub: int = int(cult.substage_index)
		substage_dist[sub] = int(substage_dist.get(sub, 0)) + 1
		var prog: int = int(cult.progress_to_next_realm)
		progress_max = maxi(progress_max, prog)
		if prog >= 8000:
			progress_ge_substage += 1
		var hp: int = int(c.vital_state.health)
		if hp < 60:
			health_lt60 += 1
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
		# 当前阶段已掌握数
		var st: Dictionary = stage_books.progress(c)
		if int(st.get("mastered_count", 0)) >= 4:
			mastered_ge4 += 1

	print("PROBE_RESULT " + JSON.stringify({
		"seed": seed, "months": months,
		"pill_total": pill_total, "pill_owned": pill_owned,
		"core_total": core_total, "core_owned": core_owned,
		"book_total": book_total, "book_accessible": book_accessible,
		"total_alive": total_alive, "fetal_alive": fetal_alive,
		"realm_dist": realm_dist, "substage_dist": substage_dist,
		"at_realm_gate": at_realm_gate,
		"owns_pill_at_gate": owns_pill_at_gate,
		"owns_core_at_gate": owns_core_at_gate,
		"health_lt60": health_lt60,
		"mastered_ge4": mastered_ge4,
		"progress_max": progress_max,
		"progress_ge8000": progress_ge_substage,
	}))
	quit(0)
