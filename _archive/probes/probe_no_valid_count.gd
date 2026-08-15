extends SceneTree

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const REGRESSION_SEED: int = 271828
const TARGET_YEAR_COUNT: int = 10

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var calendar := CalendarService.new()
	calendar.load_default_tables()
	var target_month_count: int = calendar.get_month_count_before_year(TARGET_YEAR_COUNT)
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(REGRESSION_SEED)
	if not errors.is_empty():
		print("INIT_ERROR ", " | ".join(errors))
		quit(1)
		return
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	controller.set_display_speed(&"instant")
	controller.run_continuously()
	var update_count: int = target_month_count * 6
	for i in range(update_count):
		controller.update(0.0)
	controller.pause()
	var bad := 0
	for summary in session.get_character_summaries():
		var detail: RefCounted = session.get_character_detail(summary.runtime_id)
		var objs := []
		for issue in detail.issues:
			if StringName(issue["issue_type_id"]) == &"issue_no_valid_plan":
				objs.append({"rid": int(issue["runtime_id"]), "status": String(issue["status"]), "close": String(issue.get("close_reason_code", "")), "occ": int(issue.get("occurrence_count", 0))})
		if objs.size() != 1:
			bad += 1
			print("NO_VALID_MISMATCH name=%s count=%d %s" % [summary.display_name, objs.size(), JSON.stringify(objs)])
	print("NO_VALID_PROBE done total_chars_with_mismatch=%d" % bad)
	quit(0)
