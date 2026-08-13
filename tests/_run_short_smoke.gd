extends SceneTree

# 短程整链冒烟：启动 m1 会话跑 12 个月，确认新增的寿元丹候选/评分 g7/调度分支
# 在真实仿真中不崩、无流程错误（不校验确定性哈希——改动会重冻，留待 Task #32）。
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(271828)
	if not errors.is_empty():
		print("SHORT_SMOKE_INIT_FAIL: %s" % " | ".join(errors))
		quit(1)
		return
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(&"slow") or not controller.run_continuously():
		print("SHORT_SMOKE_FAIL: 无法启动")
		quit(1)
		return
	var months := 12
	var phases := months * 6
	for i: int in range(phases):
		if not controller.update(1.0):
			print("SHORT_SMOKE_FAIL: 第%d次阶段未执行" % i)
			quit(1)
	controller.pause()
	var flow := session.get_flow_control_state()
	var overview := session.get_world_overview()
	print("SHORT_SMOKE month=%d event_count=%d next_runtime_id=%d hash=%s" % [
		flow.get("month_index"), overview.event_count, overview.next_runtime_id, overview.state_hash])
	print("SHORT_SMOKE_OK")
	quit(0)
