extends SceneTree

## 聚集诊断：12月每2月统计同地2+人地点数 + 角色忙碌占比 + 战斗事件。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const PHASES_PER_MONTH: int = 6

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(271828)
	if not errors.is_empty():
		print("PROBE_ERR ", " | ".join(errors))
		quit(1)
		return
	var controller: RefCounted = RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(&"instant") or not controller.run_continuously():
		print("PROBE_ERR controller_start_failed")
		quit(1)
		return
	var snapshots: Array = []
	for month: int in range(12):
		for phase: int in range(PHASES_PER_MONTH):
			if not controller.update(0.0):
				print("PROBE_ERR update_failed")
				quit(1)
				return
		if (month + 1) % 2 == 0:
			var ws: Variant = session.get_world_state_reference()
			var by_loc: Dictionary = {}
			var busy := 0
			var total := 0
			for chd in ws.characters.to_canonical_array():
				var c: Variant = ws.characters.get_character(int(chd["runtime_id"]))
				if c == null or c.life_state != &"alive":
					continue
				total += 1
				if c.decision_state.foreground_job_runtime_id > 0:
					busy += 1
				var loc := int(c.location_runtime_id)
				if not by_loc.has(loc):
					by_loc[loc] = 0
				by_loc[loc] = int(by_loc[loc]) + 1
			var ge2 := 0
			for loc_id: int in by_loc:
				if int(by_loc[loc_id]) >= 2:
					ge2 += 1
			var combat_events := 0
			for raw_ev: Dictionary in ws.event_store.to_canonical_array():
				if String(raw_ev.get("event_type", "")) == "combat_initiated":
					combat_events += 1
			snapshots.append({"m": month + 1, "ge2_locations": ge2, "busy_ratio": snappedf(float(busy) / float(maxi(total, 1)), 0.01), "combat_events": combat_events})
	controller.pause()
	print("CROWD " + JSON.stringify(snapshots))
	quit(0)
