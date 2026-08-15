extends SceneTree

## 参数化演进测试：--seed=N --months=M --dump-events=<path>（默认 271828 / 120 / 不落盘）
## 输出 EVOLVE_* 标记 + 健康报告 JSON + 1.8/1.9 显式事件计数 + 可选事件流落盘（P0 叙事探针）。

const WAR_EVENT_TYPES := [
	"territory_war_declared",
	"organization_territory_lost",
	"organization_territory_gained",
	"territory_war_won",
	"territory_war_defended",
]
const JOIN_EVENT_TYPES := [
	"character_joined_organization",
	"character_recruited_to_organization",
]

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var seed: int = 271828
	var months: int = 120
	var dump_events_path := ""
	for arg: String in args:
		if arg.begins_with("--seed="):
			seed = arg.get_slice("=", 1).to_int()
		if arg.begins_with("--months="):
			months = arg.get_slice("=", 1).to_int()
		if arg.begins_with("--dump-events="):
			dump_events_path = arg.get_slice("=", 1)

	var session := SimulationSession.new()
	var errors := session.initialize(seed)
	if not errors.is_empty():
		printerr("INIT_FAIL: " + " | ".join(errors))
		quit(2)
		return

	var controller := SimulationRunController.new(session)
	controller.set_display_speed(&"instant")
	controller.run_continuously()

	var total_phases := months * 6
	for i in range(total_phases):
		if not controller.update(0.0):
			printerr("PHASE_FAIL month=%d" % (i / 6))
			quit(2)
			return

	controller.pause()
	var report := session.get_simulation_health_report(months)

	# 1.8 / 1.9 显式事件计数
	var ws: Variant = session.get_world_state_reference()
	var events: Array = ws.event_store.to_canonical_array()

	# P0 叙事探针：可选事件流落盘（缺省不落盘，保持既有行为不变）。
	if not dump_events_path.is_empty():
		var dump := {
			"seed": seed,
			"months": months,
			"world_seed": report.get("world_seed", seed),
			"events": events,
		}
		var dump_file := FileAccess.open(dump_events_path, FileAccess.WRITE)
		if dump_file == null:
			printerr("DUMP_EVENTS_FAIL cannot open: %s" % dump_events_path)
		else:
			dump_file.store_string(JSON.stringify(dump))
			dump_file.close()
			print("EVOLVE_DUMP_EVENTS %s count=%d" % [dump_events_path, events.size()])
	var war_count := 0
	var join_count := 0
	var join_joined := 0
	var join_recruited := 0
	for ev: Dictionary in events:
		var et: String = ev.get("event_type", "")
		if WAR_EVENT_TYPES.has(et):
			war_count += 1
		if JOIN_EVENT_TYPES.has(et):
			join_count += 1
			if et == "character_joined_organization":
				join_joined += 1
			elif et == "character_recruited_to_organization":
				join_recruited += 1

	print("EVOLVE_BEGIN seed=%d months=%d total_events=%d" % [seed, months, events.size()])
	print("EVOLVE_WAR_EVENTS %d" % war_count)
	print("EVOLVE_JOIN_EVENTS %d" % join_count)
	print("EVOLVE_JOIN_BREAKDOWN joined=%d recruited=%d" % [join_joined, join_recruited])
	print("EVOLVE_HEALTH_JSON %s" % JSON.stringify(report))
	var has_failures := not (report.get("failures", []) as Array).is_empty()
	print("EVOLVE_END seed=%d months=%d failures=%d" % [seed, months, report.get("failures", []).size()])
	quit(1 if has_failures else 0)
