extends SceneTree

## 抢书链路诊断：60月事件流中 plunder/vengeance/conflict 战斗计数 +
## 逐人复刻 _plunder_need 判定（known+trust<30+持有想要物）+ 书的所有者分布。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const CONFIG_SERVICE_SCRIPT := preload("res://src/sim/config/config_service.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")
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
	var stage_books: RefCounted = STAGE_BOOK_SCRIPT.new(catalog)

	# 1) 事件流：combat_initiated 按 reason 分组
	var combat_by_reason: Dictionary = {}
	var combat_total: int = 0
	var combat_resolved_total: int = 0
	for raw_ev: Dictionary in ws.event_store.to_canonical_array():
		var et: String = String(raw_ev.get("event_type", ""))
		if et == "combat_initiated":
			combat_total += 1
			var reason: String = String((raw_ev.get("structured_payload", {}) as Dictionary).get("reason", "conflict"))
			combat_by_reason[reason] = int(combat_by_reason.get(reason, 0)) + 1
		elif et == "combat_resolved":
			combat_resolved_total += 1

	# 2) 逐人：抢书需求判定（复刻 interaction_resolver._plunder_need + _wants_item 窄口径）
	var known_hist: Dictionary = {}
	var with_active_plunder_issue: int = 0
	var plunder_need_any: int = 0
	var plunder_need_book: int = 0
	var total_alive: int = 0
	var trust_ge30_excluded: int = 0
	for chd in ws.characters.to_canonical_array():
		var c: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c == null or c.life_state != &"alive":
			continue
		total_alive += 1
		var known: int = c.decision_state.cognition.known_character_runtime_ids.size()
		known_hist[known] = int(known_hist.get(known, 0)) + 1
		for issue: Variant in c.decision_state.issues:
			if issue.issue_type_id == &"issue_plunder_pursuit" and issue.is_active():
				with_active_plunder_issue += 1
				break
		var need := &""
		var need_is_book := false
		for known_id: int in c.decision_state.cognition.known_character_runtime_ids:
			if known_id == c.runtime_id:
				continue
			if _trust(c, known_id) >= 30:
				trust_ge30_excluded += 1
				continue
			var holder: Variant = ws.characters.get_character(known_id)
			if holder == null or holder.life_state != &"alive":
				continue
			for item: Variant in ws.items.get_items_owned_by(known_id):
				if _wants(ws, c, item, stage_books):
					need = item.definition_id
					need_is_book = _is_book(item.definition_id)
					break
			if not need.is_empty():
				break
		if not need.is_empty():
			plunder_need_any += 1
			if need_is_book:
				plunder_need_book += 1

	# 3) 书的所有者分布（60月时点）
	var book_total: int = 0
	var book_owned_by_char: int = 0
	var book_owners: Dictionary = {}
	var book_unowned_on_ground: int = 0
	var book_in_containers: int = 0
	for raw_it: Dictionary in ws.items.to_canonical_array():
		var did: StringName = StringName(raw_it.get("definition_id", &""))
		if not _is_book(did):
			continue
		book_total += 1
		var owner: int = int(raw_it.get("owner_character_runtime_id", 0))
		if owner > 0:
			book_owned_by_char += 1
			book_owners[owner] = int(book_owners.get(owner, 0)) + 1
		elif int(raw_it.get("container_item_runtime_id", 0)) > 0:
			book_in_containers += 1
		else:
			book_unowned_on_ground += 1

	print("PLUNDER_DIAG " + JSON.stringify({
		"seed": seed, "months": months, "total_alive": total_alive,
		"combat_total": combat_total, "combat_by_reason": combat_by_reason,
		"combat_resolved_total": combat_resolved_total,
		"known_hist": known_hist,
		"with_active_plunder_issue": with_active_plunder_issue,
		"plunder_need_any": plunder_need_any,
		"plunder_need_book": plunder_need_book,
		"trust_ge30_excluded": trust_ge30_excluded,
		"book_total": book_total, "book_owned_by_char": book_owned_by_char,
		"book_owners_dist": book_owners, "book_unowned_on_ground": book_unowned_on_ground,
		"book_in_containers": book_in_containers,
	}))
	quit(0)


func _trust(c: Variant, target_runtime_id: int) -> int:
	for relationship: Variant in c.decision_state.relationships:
		if relationship.target_kind == &"character" and relationship.target_runtime_id == target_runtime_id:
			return int(relationship.trust)
	return 0


func _is_book(iid: StringName) -> bool:
	var s := String(iid)
	return s.begins_with("item_book") or s.begins_with("item_manual")


func _wants(ws: Variant, c: Variant, item: Variant, stage_books: RefCounted) -> bool:
	var iid: StringName = item.definition_id
	for mine: Variant in ws.items.get_items_owned_by(c.runtime_id):
		if mine.definition_id == iid:
			return false
	var cult: Variant = c.cultivation_state
	if iid == &"item_breakthrough_pill":
		return cult.substage_index < 3 and cult.progress_to_next_realm >= 800
	if iid == &"item_realm_core":
		return cult.substage_index == 3 and cult.progress_to_next_realm >= 6000
	if _is_book(iid):
		if stage_books != null:
			for ch: StringName in item.content_chapter_ids:
				if stage_books.is_current_stage_missing(c, ch):
					return true
		else:
			for ch: StringName in item.content_chapter_ids:
				if not cult.mastered_chapter_ids.has(ch):
					return true
	return false
