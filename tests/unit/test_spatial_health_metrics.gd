extends RefCounted

## 6B.8 T1：空间健康度量仪表的口径正确性与只读性。
##
## 覆盖：
##  1. 指标键齐全（移动时间占比 / 在途比例 / 三大块 / 失败原因 / 路径缓存 / 地点利用率）。
##  2. 时间预算恒等式：三大块 + 其他 + 移动 == 总时长；比例值域与归一化正确。
##  3. 统计口径与权威状态一致（移动 Job 数、在途人数、存活人数、地点占用直接可复核）。
##  4. 审计只读：不改权威哈希，也不得触发新的路径查询污染缓存计数。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const AUDIT_SERVICE_SCRIPT := preload("res://src/sim/diagnostics/simulation_health_audit_service.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")

const REQUIRED_METRIC_KEYS: Array[String] = [
	"spatial_alive_character_count", "spatial_job_record_count",
	"behavior_minutes_cultivation", "behavior_minutes_acquisition", "behavior_minutes_social",
	"behavior_minutes_other", "behavior_minutes_movement", "behavior_minutes_total",
	"movement_time_ratio", "pillar_ratio_cultivation", "pillar_ratio_acquisition", "pillar_ratio_social",
	"behavior_count_cultivation", "behavior_count_acquisition", "behavior_count_social", "behavior_count_other",
	"pillar_count_ratio_cultivation", "pillar_count_ratio_acquisition", "pillar_count_ratio_social",
	"in_transit_character_count", "in_transit_ratio",
	"move_job_count", "move_job_failed_count", "move_failure_reasons",
	"location_count", "occupied_location_count", "location_utilization_ratio", "occupied_subgrid_count",
	"hotspot_location_runtime_id", "hotspot_character_count",
	"path_cache_size", "path_query_count", "path_cache_hits", "path_cache_misses", "path_cache_hit_ratio",
]


func run() -> Array[String]:
	var failures: Array[String] = []
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(271828)
	if not errors.is_empty():
		return ["6B.8 度量初始化失败：%s" % " | ".join(errors)]
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	controller.set_display_speed(&"instant")
	controller.run_continuously()
	for _phase: int in range(12 * 6):
		if not controller.update(0.0):
			return ["6B.8 度量样本推进失败。"]
	controller.pause()

	var hash_before: String = session.calculate_state_hash()
	var cache_before: Dictionary = SGS.path_cache_stats()
	var queries_before: int = int(cache_before.get("hits", 0)) + int(cache_before.get("misses", 0))

	var service: RefCounted = AUDIT_SERVICE_SCRIPT.new()
	var report: Dictionary = service.build_report(session, 12)
	var metrics: Dictionary = report.get("metrics", {})

	# 1) 指标键齐全。
	for key: String in REQUIRED_METRIC_KEYS:
		if not metrics.has(key):
			failures.append("6B.8 健康报告缺少空间度量键：%s" % key)
	if not failures.is_empty():
		return failures

	# 4) 只读性：审计不得改哈希，也不得新增路径查询。
	var cache_after: Dictionary = SGS.path_cache_stats()
	var queries_after: int = int(cache_after.get("hits", 0)) + int(cache_after.get("misses", 0))
	if session.calculate_state_hash() != hash_before:
		failures.append("6B.8 空间审计改变了权威状态哈希。")
	if queries_after != queries_before:
		failures.append("6B.8 空间审计触发了 %d 次新的路径查询，污染了缓存计数。" % [queries_after - queries_before])

	# 2) 时间预算恒等式与比例归一化。
	var cultivation: int = int(metrics["behavior_minutes_cultivation"])
	var acquisition: int = int(metrics["behavior_minutes_acquisition"])
	var social: int = int(metrics["behavior_minutes_social"])
	var other: int = int(metrics["behavior_minutes_other"])
	var movement: int = int(metrics["behavior_minutes_movement"])
	var total: int = int(metrics["behavior_minutes_total"])
	if cultivation + acquisition + social + other + movement != total:
		failures.append("6B.8 行为时间不守恒：%d+%d+%d+%d+%d != %d" % [cultivation, acquisition, social, other, movement, total])
	if total <= 0:
		failures.append("6B.8 观察窗口内没有累计任何行为时长，度量无效。")
	else:
		var expected_move_ratio: float = float(movement) / float(total)
		if absf(float(metrics["movement_time_ratio"]) - expected_move_ratio) > 0.0001:
			failures.append("6B.8 移动时间占比与分钟数不一致。")
	var pillar_total: int = cultivation + acquisition + social + other
	if pillar_total > 0:
		var ratio_sum: float = float(metrics["pillar_ratio_cultivation"]) + float(metrics["pillar_ratio_acquisition"]) + float(metrics["pillar_ratio_social"])
		if ratio_sum > 1.0001 or ratio_sum < 0.0:
			failures.append("6B.8 三大块占比之和 %.4f 越界（其余部分应归入 other）。" % ratio_sum)
	for ratio_key: String in ["movement_time_ratio", "in_transit_ratio", "location_utilization_ratio", "path_cache_hit_ratio"]:
		var value: float = float(metrics[ratio_key])
		if value < 0.0 or value > 1.0:
			failures.append("6B.8 比例指标 %s=%.4f 越界。" % [ratio_key, value])

	# 3) 统计口径与权威状态一致。
	failures.append_array(_cross_check_against_world(session, metrics))
	return failures


func _cross_check_against_world(session: RefCounted, metrics: Dictionary) -> Array[String]:
	var failures: Array[String] = []
	var world: Variant = session.get_world_state_reference()
	if world == null:
		return ["6B.8 无法访问权威世界状态以复核度量。"]
	var alive: int = 0
	var move_jobs: int = 0
	var move_failed: int = 0
	var job_records: int = 0
	var in_transit: int = 0
	var locations: Dictionary = {}
	var subgrids: Dictionary = {}
	for character_runtime_id: int in world.characters.get_runtime_ids():
		var character: Variant = world.characters.get_character(character_runtime_id)
		if character == null or character.life_state != &"alive":
			continue
		alive += 1
		locations[str(character.location_runtime_id)] = true
		subgrids[SGS.subgrid_key(character.subgrid_x, character.subgrid_y)] = true
		if character.decision_state == null:
			continue
		var foreground: int = character.decision_state.foreground_job_runtime_id
		for raw_job: Variant in character.decision_state.jobs:
			job_records += 1
			if StringName(raw_job.job_type) != &"move":
				continue
			move_jobs += 1
			if StringName(raw_job.status) == &"failed":
				move_failed += 1
			if StringName(raw_job.status) == &"running" and int(raw_job.runtime_id) == foreground:
				in_transit += 1
	_expect_equal(failures, int(metrics["spatial_alive_character_count"]), alive, "存活人物计数")
	_expect_equal(failures, int(metrics["spatial_job_record_count"]), job_records, "Job 记录计数")
	_expect_equal(failures, int(metrics["move_job_count"]), move_jobs, "移动 Job 计数")
	_expect_equal(failures, int(metrics["move_job_failed_count"]), move_failed, "移动失败计数")
	_expect_equal(failures, int(metrics["in_transit_character_count"]), in_transit, "在途人物计数")
	_expect_equal(failures, int(metrics["occupied_location_count"]), locations.size(), "有人驻留地点计数")
	_expect_equal(failures, int(metrics["occupied_subgrid_count"]), subgrids.size(), "占用亚格计数")
	_expect_equal(failures, int(metrics["location_count"]), world.map_state.get_location_count(), "地点总数")
	var reason_total: int = 0
	for raw_reason: Variant in (metrics["move_failure_reasons"] as Dictionary).values():
		reason_total += int(raw_reason)
	_expect_equal(failures, reason_total, move_failed, "移动失败原因分布总数")
	# 热点必须真实存在且不超过存活人数。
	var hotspot_count: int = int(metrics["hotspot_character_count"])
	if hotspot_count > alive:
		failures.append("6B.8 热点人数 %d 超过存活人数 %d。" % [hotspot_count, alive])
	if alive > 0 and hotspot_count <= 0:
		failures.append("6B.8 存在存活人物却未识别出任何热点地点。")
	return failures


func _expect_equal(failures: Array[String], actual: int, expected: int, label: String) -> void:
	if actual != expected:
		failures.append("6B.8 %s 口径不一致：报告=%d 权威=%d" % [label, actual, expected])
