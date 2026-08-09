extends SceneTree

## 试点长跑度量（掉落池经济校准）：0 干预跑 N 月，输出 PILOT_RESULT JSON。
## 覆盖：行为分布三柱 / 地点利用率 / 结局与境界分布 / 节点经济产出（丹/核心/功法书）。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const AUDIT_SCRIPT := preload("res://src/sim/diagnostics/simulation_health_audit_service.gd")
const PHASES_PER_MONTH: int = 6


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var seed: int = 271828
	var months: int = 360
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			seed = int(arg.get_slice("=", 1))
		elif arg.begins_with("--months="):
			months = int(arg.get_slice("=", 1))
	var result := _run_pilot(seed, months)
	print("PILOT_RESULT %s" % JSON.stringify(result))
	quit(0 if bool(result.get("completed", false)) else 1)


func _run_pilot(seed: int, months: int) -> Dictionary:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(seed)
	if not errors.is_empty():
		return {"completed": false, "error": " | ".join(errors)}
	var controller: RefCounted = RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(&"instant") or not controller.run_continuously():
		return {"completed": false, "error": "controller_start_failed"}
	# 锚点 E 时间积分（2B）：逐月采样"曾被踏足过的地点"，快照口径无法回答这个问题。
	var audit: RefCounted = AUDIT_SCRIPT.new()
	for month: int in range(months):
		for phase: int in range(PHASES_PER_MONTH):
			if not controller.update(0.0):
				return {"completed": false, "error": "update_failed_at_%d" % (month * PHASES_PER_MONTH + phase)}
		audit.observe_spatial_coverage(session)
	controller.pause()
	var flow := session.get_flow_control_state()
	var report: Dictionary = audit.build_report(session, mini(months, 120))
	var metrics: Dictionary = report.get("metrics", {})
	# 人物层面统计：境界分布 / 结局分布（从 summaries + details）。
	var realm_counts: Dictionary = {}
	var outcome_counts: Dictionary = {}
	var char_total: int = 0
	var alive_count: int = 0
	for summary: RefCounted in session.get_character_summaries():
		char_total += 1
		if summary.life_state == &"alive":
			alive_count += 1
		var realm_id: StringName = StringName(summary.realm_definition_id)
		realm_counts[String(realm_id)] = int(realm_counts.get(String(realm_id), 0)) + 1
		var cause_key: String = "alive" if summary.life_state == &"alive" else "dead"
		outcome_counts[cause_key] = int(outcome_counts.get(cause_key, 0)) + 1
	return {
		"alive_count": alive_count,
		"behavior_pillar_acquisition": float(metrics.get("pillar_ratio_acquisition", 0.0)),
		"behavior_pillar_cultivation": float(metrics.get("pillar_ratio_cultivation", 0.0)),
		"behavior_pillar_social": float(metrics.get("pillar_ratio_social", 0.0)),
		"char_total": char_total,
		"completed": true,
		"in_transit_ratio": float(metrics.get("in_transit_ratio", 0.0)),
		"destination_coverage_ratio": float(metrics.get("destination_coverage_ratio", 0.0)),
		"destination_location_count": int(metrics.get("destination_location_count", 0)),
		"destination_utilization_ratio": float(metrics.get("destination_utilization_ratio", 0.0)),
		"location_count": int(metrics.get("location_count", 0)),
		"location_coverage_ratio": float(metrics.get("location_coverage_ratio", 0.0)),
		"location_coverage_sample_count": int(metrics.get("location_coverage_sample_count", 0)),
		"location_utilization_ratio": float(metrics.get("location_utilization_ratio", 0.0)),
		"month_index": int(flow.get("month_index", -1)),
		"months": months,
		"never_visited_destination_by_type": metrics.get("never_visited_destination_by_type", {}),
		"never_visited_destination_count": int(metrics.get("never_visited_destination_count", 0)),
		"occupied_destination_count": int(metrics.get("occupied_destination_count", 0)),
		"occupied_location_count": int(metrics.get("occupied_location_count", 0)),
		"org_arc_counts": {
			"collapsed": int(metrics.get("organization_arc_collapsed", 0)),
			"fall": int(metrics.get("organization_arc_fall", 0)),
			"rise": int(metrics.get("organization_arc_rise", 0)),
			"rise_then_fall": int(metrics.get("organization_arc_rise_then_fall", 0)),
			"stable": int(metrics.get("organization_arc_stable", 0)),
		},
		"org_end_count": int(metrics.get("organization_count", 0)),
		"org_start_count": int(metrics.get("organization_start_count", 0)),
		"outcome_counts": outcome_counts,
		"path_cache_hit_ratio": float(metrics.get("path_cache_hit_ratio", 0.0)),
		"population_count": int(metrics.get("population_count", 0)),
		"realm_counts": realm_counts,
		"seed": int(report.get("world_seed", seed)),
		"spatial_alive_character_count": int(metrics.get("spatial_alive_character_count", alive_count)),
		"warnings": report.get("warnings", []),
	}
