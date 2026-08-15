extends SceneTree

## 抄书流转断点：统计灵石供给、交易事件、副本堆积。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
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

	# 事件：交易
	var trade_total: int = 0
	var scan_total: int = 0
	var scent_total: int = 0
	for raw_ev: Dictionary in ws.event_store.to_canonical_array():
		var et: String = String(raw_ev.get("event_type", ""))
		if et == "trade_concluded":
			trade_total += 1
		elif et == "item_scent_detected":
			scent_total += 1

	# 物品：灵石 / 副本 / 原书
	var stone_total: int = 0
	var stone_owners: int = 0
	var stone_ge10: int = 0
	var copy_total: int = 0
	var copy_owners: Dictionary = {}
	var book_orig_total: int = 0
	for raw_it: Dictionary in ws.items.to_canonical_array():
		var did: StringName = StringName(raw_it.get("definition_id", &""))
		var owner: int = int(raw_it.get("owner_character_runtime_id", 0))
		var qty: int = int(raw_it.get("quantity", 0))
		if did == &"item_spirit_stone":
			stone_total += qty
			if owner > 0:
				stone_owners += 1
				if qty >= 10:
					stone_ge10 += 1
		elif did == &"item_copied_technique_manual":
			copy_total += 1
			copy_owners[owner] = int(copy_owners.get(owner, 0)) + 1
		elif String(String(did)).begins_with("item_book"):
			book_orig_total += 1

	print("TRADE_DIAG " + JSON.stringify({
		"seed": seed, "months": months,
		"trade_concluded": trade_total,
		"item_scent_detected": scent_total,
		"spirit_stone_total": stone_total, "spirit_stone_owners": stone_owners, "spirit_stone_ge10": stone_ge10,
		"copied_manual_total": copy_total, "copied_manual_owner_dist": copy_owners,
		"original_book_total": book_orig_total,
	}))
	quit(0)
