extends SceneTree

# 批次3 / #43 审计/UI 验证（临时，验证后删除）。
# 1) load() 编译检查 m1_workbench.gd（UI 节点无法 headless 实例化，仅验证无解析错误）
# 2) 运行 24 个月后构建健康审计，核对新增工资/仙稻池指标与 markdown 渲染。
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const AUDIT_SCRIPT := preload("res://src/sim/diagnostics/simulation_health_audit_service.gd")

const DEFAULT_SEED: int = 271828
const RUN_MONTHS: int = 24

var _failures: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	print("==== #43 审计/UI 验证开始 ====")
	_check_compile()
	_check_audit()
	if _failures.is_empty():
		print("==== #43 验证结果: PASS ====")
		quit(0)
	else:
		print("==== #43 验证结果: FAIL ====")
		for f: String in _failures:
			print("  - %s" % f)
		quit(1)


func _check_compile() -> void:
	var wb_script: Variant = load("res://src/app/m1_workbench.gd")
	if wb_script == null:
		_failures.append("m1_workbench.gd 编译失败（load 返回 null）")
	else:
		print("m1_workbench.gd 编译 OK")


func _check_audit() -> void:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(DEFAULT_SEED)
	if not errors.is_empty():
		_failures.append("session.init: %s" % " | ".join(errors))
		return
	var controller: Variant = RUN_CONTROLLER_SCRIPT.new(session)
	controller.set_display_speed(&"instant")
	controller.run_continuously()
	var done := 0
	var ok := true
	while done < RUN_MONTHS and ok:
		for _phase: int in range(6):
			if not controller.update(0.0):
				ok = false
				break
		if not ok:
			break
		done += 1
	controller.pause()
	var flow: Dictionary = session.get_flow_control_state()
	if flow.get("status") == &"error_paused":
		var world: Variant = session.get_world_state_reference()
		if world != null and world.event_store != null:
			for e: Dictionary in world.event_store.to_canonical_array():
				if String(e.get("event_type", "")) == "simulation_phase_failed":
					print("PHASE_FAIL payload: %s" % str(e.get("structured_payload", {})))
		_failures.append("运行在 month=%d 过早停止: code=%s phase=%s" % [done, flow.get("last_error_code"), flow.get("phase_id")])
		return
	var audit: Variant = AUDIT_SCRIPT.new()
	var report: Dictionary = audit.build_report(session, RUN_MONTHS)
	var metrics: Dictionary = report.get("metrics", {})
	var pool_total: int = int(metrics.get("organization_pool_rice_total", -1))
	var deferred_total: int = int(metrics.get("organization_deferred_wage_rice_total", -1))
	var deferred_orgs: int = int(metrics.get("wage_deferred_organization_count", -1))
	var paid_events: int = int(metrics.get("wage_paid_event_count", -1))
	var deferred_events: int = int(metrics.get("wage_deferred_event_count", -1))
	print("audit wage metrics: pool_total=%d deferred_total=%d deferred_orgs=%d paid_events=%d deferred_events=%d" % [
		pool_total, deferred_total, deferred_orgs, paid_events, deferred_events])
	if pool_total < 0:
		_failures.append("缺少 organization_pool_rice_total 指标")
	if paid_events + deferred_events <= 0:
		_failures.append("工资相关事件总数为 0，应 > 0")
	if deferred_total < 0 or deferred_orgs < 0 or deferred_events < 0:
		_failures.append("欠薪指标异常")
	var markdown: String = audit.format_markdown(report)
	if not markdown.contains("宗门仙稻"):
		_failures.append("markdown 缺少宗门仙稻行")
	else:
		for line: String in markdown.split("\n"):
			if line.contains("宗门仙稻"):
				print("markdown line: %s" % line)
				break
	if markdown.contains("欠薪") and (String(report.get("status", "")) in ["warn", "fail"]):
		print("欠薪警告已进入状态: %s" % String(report.get("status", "")))
