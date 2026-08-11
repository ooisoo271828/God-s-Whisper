extends SceneTree

## B3 体验验收辅助：抽取代表性事件样本（战斗/死亡/仇恨/挑战），供定性 rubric 评审。
## 用法：--seed=271828 --months=124 --limit=12

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const PHASES_PER_MONTH: int = 6


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var seed: int = 271828
	var months: int = 124
	var limit: int = 12
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			seed = int(arg.get_slice("=", 1))
		elif arg.begins_with("--months="):
			months = int(arg.get_slice("=", 1))
		elif arg.begins_with("--limit="):
			limit = int(arg.get_slice("=", 1))
	var result := _run_probe(seed, months, limit)
	print("EVENT_SAMPLES %s" % JSON.stringify(result))
	quit(0 if bool(result.get("completed", false)) else 1)


func _run_probe(seed: int, months: int, limit: int) -> Dictionary:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(seed)
	if not errors.is_empty():
		return {"completed": false, "error": " | ".join(errors)}
	var controller: RefCounted = RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(&"instant") or not controller.run_continuously():
		return {"completed": false, "error": "controller_start_failed"}
	var world: Variant = session.get_world_state_reference()
	for month: int in range(months):
		for phase: int in range(PHASES_PER_MONTH):
			if not controller.update(0.0):
				return {"completed": false, "error": "update_failed_at_%d" % (month * PHASES_PER_MONTH + phase)}
	controller.pause()
	var ws: Variant = session.get_world_state_reference()
	# 名称解析器：runtime_id -> 姓名（用于让样本可读）
	var name_by_id: Dictionary = {}
	for summary: RefCounted in session.get_character_summaries():
		name_by_id[int(summary.runtime_id)] = String(summary.display_name)
	# 收集目标事件类型，按时间序取样
	var wanted: Array[String] = [
		"combat_initiated", "combat_resolved", "character_died",
		"wilderness_challenge_resolved", "hatred_created",
	]
	var samples: Array[Dictionary] = []
	var counts: Dictionary = {}
	var _printed_raw := false
	for ev: Variant in ws.event_store.to_canonical_array():
		var et: String = String(ev.get("event_type", ""))
		if not wanted.has(et):
			continue
		counts[et] = int(counts.get(et, 0)) + 1
		if not _printed_raw:
			_printed_raw = true
			printerr("RAW_EVENT %s" % JSON.stringify(ev))
		if samples.size() < limit:
			var actor_ids: Array = ev.get("actor_ids", [])
			var target_ids: Array = ev.get("target_ids", [])
			var actor_id := 0
			if not actor_ids.is_empty():
				actor_id = int(actor_ids[0])
			var target_id := 0
			if not target_ids.is_empty():
				target_id = int(target_ids[0])
			var payload: Dictionary = ev.get("structured_payload", {})
			var detail := ""
			if not payload.is_empty():
				detail = "%s(难度%d, 胜者%d, 血量%d→%d, 伤势%d→%d, 月%d)" % [
					String(payload.get("challenge_definition_id", "")),
					int(payload.get("difficulty", 0)),
					int(payload.get("combat_winner_runtime_id", 0)),
					int(payload.get("input_health", 0)),
					int(payload.get("output_health", 0)),
					int(payload.get("input_injury_severity", 0)),
					int(payload.get("output_injury_severity", 0)),
					int(payload.get("month_index", 0)),
				]
			samples.append({
				"event_type": et,
				"sim_tick": int(ev.get("world_tick", 0)),
				"actor": name_by_id.get(actor_id, "id_%d" % actor_id),
				"target": name_by_id.get(target_id, "id_%d" % target_id),
				"location_runtime_id": int(ev.get("location_runtime_id", 0)),
				"result_code": String(ev.get("result_code", "")),
				"detail": detail,
			})
	return {
		"completed": true,
		"counts": counts,
		"months": months,
		"seed": seed,
		"samples": samples,
	}
