extends SceneTree

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const AUDIT_SERVICE_SCRIPT := preload("res://src/sim/diagnostics/simulation_health_audit_service.gd")
const DEFAULT_SEED: int = 271828
const PHASES_PER_MONTH: int = 6


func _init() -> void:
	call_deferred("_run_audit")


func _run_audit() -> void:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(DEFAULT_SEED)
	if not errors.is_empty():
		push_error("健康审计初始化失败：%s" % " | ".join(errors))
		quit(2)
		return
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	controller.set_display_speed(&"instant")
	controller.run_continuously()
	var checkpoints: Array[int] = [24, 60, 120]
	var completed_months := 0
	var service: RefCounted = AUDIT_SERVICE_SCRIPT.new()
	var has_failures := false
	for checkpoint: int in checkpoints:
		for _phase: int in range((checkpoint - completed_months) * PHASES_PER_MONTH):
			if not controller.update(0.0):
				push_error("健康审计运行到 %d 个月时阶段推进失败。" % checkpoint)
				quit(2)
				return
		completed_months = checkpoint
		controller.pause()
		var report: Dictionary = session.get_simulation_health_report(checkpoint)
		has_failures = has_failures or not (report.get("failures", []) as Array).is_empty()
		print("HEALTH_AUDIT_BEGIN months=%d" % checkpoint)
		print(service.format_markdown(report))
		print("HEALTH_AUDIT_JSON %s" % JSON.stringify(report))
		print("HEALTH_AUDIT_END months=%d" % checkpoint)
		if checkpoint != checkpoints[-1]:
			controller.run_continuously()
	quit(1 if has_failures else 0)
