extends SceneTree

## 死亡原因分布诊断：60月按 death_cause_code 统计 + 昏迷发生统计。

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
	for month: int in range(60):
		for phase: int in range(PHASES_PER_MONTH):
			if not controller.update(0.0):
				print("PROBE_ERR update_failed")
				quit(1)
				return
	controller.pause()
	var ws: Variant = session.get_world_state_reference()
	var cause_dist: Dictionary = {}
	var dead: int = 0
	var alive: int = 0
	var ever_unconscious: int = 0
	for chd in ws.characters.to_canonical_array():
		var c: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c == null:
			continue
		if c.life_state == &"alive":
			alive += 1
			if int(c.vital_state.unconscious_until_sim_tick) > 0:
				ever_unconscious += 1
		else:
			dead += 1
			var cc: String = String(c.death_cause_code)
			cause_dist[cc] = int(cause_dist.get(cc, 0)) + 1
	# 昏迷状态快照（60月时点）
	var now_unconscious := 0
	for chd in ws.characters.to_canonical_array():
		var c: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c != null and c.life_state == &"alive" and int(c.vital_state.unconscious_until_sim_tick) > ws.absolute_sim_tick:
			now_unconscious += 1
	print("DEATH_DIAG " + JSON.stringify({
		"dead": dead, "alive": alive,
		"death_cause": cause_dist,
		"ever_unconscious_alive": ever_unconscious,
		"now_unconscious": now_unconscious,
	}))
	quit(0)
