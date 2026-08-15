## 仇恨表逐月追踪探针：每月 dump 新增条目，回溯 387 记恨 414 的建立时刻与原因

extends SceneTree

const MONTHS: int = 60


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var session := SimulationSession.new()
	var errors := session.initialize(271828)
	if not errors.is_empty():
		printerr("PROBE_HATRED INIT_FAIL: " + " | ".join(errors))
		quit(2)
		return
	var controller := SimulationRunController.new(session)
	controller.set_display_speed(&"instant")
	controller.run_continuously()
	var seen: Dictionary = {}
	var month := 0
	for i: int in range(MONTHS * 6):
		if not controller.update(0.0):
			printerr("PROBE_HATRED PHASE_FAIL month=%d" % (i / 6))
			quit(2)
			return
		if i % 6 != 5:
			continue
		month = i / 6
		var ws: Variant = session.get_world_state_reference()
		var entries: Array = ws.hatred_entries
		for entry: Dictionary in entries:
			var hater: int = int(entry.get("hater_runtime_id", 0))
			var target: int = int(entry.get("target_runtime_id", 0))
			if hater != 387 and target != 387:
				continue
			var key: String = "%d_%d" % [hater, target]
			if seen.has(key):
				continue
			seen[key] = true
			var reason: String = String(entry.get("reason", ""))
			var tick: int = int(entry.get("established_sim_tick", 0))
			print("PROBE_HATRED_ADD month=%d hater=%d target=%d reason=%s tick=%d" % [month, hater, target, reason, tick])
	print("PROBE_HATRED_DONE total=%d" % seen.size())
	quit(0)
