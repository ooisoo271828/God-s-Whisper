extends SceneTree

## 突破闸门诊断探针（60 月）：
## ① at_gate 角色逐项核对 realm_breakthrough 合法性（substage/progress/mastered/core/health/灵石）
## ② 全角色 mastered_count 分布（定位"凑 4 本"断点：大量 3 本=第4本难找；大量 0-1 本=研习吞吐低）
## ③ mastered>=4 但不在门口的人差什么（4 本的人为何不突破）
## 输出 GATE_DIAG 一行 JSON。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")
const CONFIG_SERVICE_SCRIPT := preload("res://src/sim/config/config_service.gd")
const PHASES_PER_MONTH: int = 6

func _init() -> void:
	print("GATE_START")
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
	var stage_books: RefCounted = STAGE_BOOK_SCRIPT.new(catalog)

	var at_gate_detail: Array = []
	var mastered_dist: Dictionary = {}
	var mastered4_not_at_gate: Array = []
	var sub3_count: int = 0
	var alive: int = 0
	var has_core_but_no_4: int = 0
	var has_4_but_no_core: int = 0

	for chd in ws.characters.to_canonical_array():
		var c: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c == null or c.life_state != &"alive":
			continue
		alive += 1
		var cult: Variant = c.cultivation_state
		var sub: int = int(cult.substage_index)
		var prog: int = int(cult.progress_to_next_realm)
		var mastered: int = int(stage_books.progress(c)["mastered_count"])
		mastered_dist[mastered] = int(mastered_dist.get(mastered, 0)) + 1
		var owns_core: bool = false
		var owns_pill: bool = false
		var stones: int = 0
		for item in ws.items.get_items_owned_by(c.runtime_id):
			if item.definition_id == &"item_realm_core":
				owns_core = true
			elif item.definition_id == &"item_breakthrough_pill":
				owns_pill = true
			elif item.definition_id == &"item_spirit_stone":
				stones += int(item.quantity)
		var hp: int = int(c.vital_state.health)
		var at_gate: bool = (sub == 3 and prog >= 8000)
		if at_gate:
			at_gate_detail.append({
				"id": String(c.definition_id), "sub": sub, "progress": prog,
				"mastered": mastered, "core": owns_core, "pill": owns_pill,
				"health": hp, "stones": stones,
				"realm": String(c.realm_definition_id),
			})
		if mastered >= 4:
			if not at_gate:
				mastered4_not_at_gate.append({
					"id": String(c.definition_id), "sub": sub, "progress": prog,
					"core": owns_core, "health": hp, "realm": String(c.realm_definition_id),
				})
		if sub == 3:
			sub3_count += 1
		if owns_core and mastered < 4:
			has_core_but_no_4 += 1
		if mastered >= 4 and not owns_core:
			has_4_but_no_core += 1

	print("GATE_DIAG " + JSON.stringify({
		"seed": seed, "months": months, "alive": alive,
		"sub3_count": sub3_count,
		"mastered_dist": mastered_dist,
		"at_gate_detail": at_gate_detail,
		"mastered4_not_at_gate": mastered4_not_at_gate,
		"has_core_but_no_4": has_core_but_no_4,
		"has_4_but_no_core": has_4_but_no_core,
	}))
	quit(0)
