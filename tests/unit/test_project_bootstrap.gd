extends RefCounted


func run() -> Array[String]:
	var failures: Array[String] = []
	var session := SimulationSession.new()
	var initialization_errors := session.initialize(12345)
	if not initialization_errors.is_empty():
		failures.append("Default session should initialize without calendar errors.")

	if not session.is_initialized():
		failures.append("SimulationSession should initialize successfully.")

	var snapshot := session.get_world_overview()
	if snapshot.status != &"READY":
		failures.append("World overview status should be READY.")
	if snapshot.world_seed != 12345:
		failures.append("World overview should expose the configured seed.")
	if snapshot.project_version != "0.5.12-inc2":
		failures.append("World overview should expose the project version.")
	if snapshot.rules_version != "0.5.11":
		failures.append("World overview should expose the rules version.")
	if snapshot.absolute_sim_tick != 0:
		failures.append("A new world should start at SimTick zero.")
	if snapshot.calendar_date == null:
		failures.append("Bootstrap snapshot should expose a lunar date.")
	if not snapshot.calendar_display.contains("甲子年 正月初一"):
		failures.append("Bootstrap date should be Jia-Zi year, first month, first day.")
	if snapshot.data_version != "inc2.2b.0":
		failures.append("Bootstrap snapshot should expose the loaded data version.")
	if snapshot.data_manifest_hash.length() != 64:
		failures.append("Bootstrap snapshot should expose a SHA-256 manifest hash.")
	if not session.advance_sim_ticks(1440):
		failures.append("Session should advance by positive SimTicks.")
	var next_day_snapshot := session.get_world_overview()
	if next_day_snapshot.calendar_date == null or next_day_snapshot.calendar_date.lunar_day != 2:
		failures.append("One elapsed day should reach the second lunar day.")
	if session.advance_sim_ticks(-1):
		failures.append("Simulation clock must reject backward movement.")
	if snapshot.log_lines.is_empty():
		failures.append("Bootstrap snapshot should expose visible startup logs.")

	return failures
