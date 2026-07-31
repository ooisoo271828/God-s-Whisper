extends SceneTree

const AUDIT_SCRIPT := preload("res://src/sim/vibrancy/vibrancy_audit_service.gd")
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")

# 默认 3 个种子，可用命令行参数覆盖：--seed=123 --seed=456 ...
const DEFAULT_SEEDS: Array[int] = [271828, 3808, 42]
const TARGET_YEARS: int = 10
const SAMPLE_MONTHS: int = 6  # 半年采样


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var seeds: Array[int] = _parse_seeds()
	var years := TARGET_YEARS
	for seed: int in seeds:
		_run_one_seed(seed, years)
	print("VIBRANCY_AUDIT_DONE seeds=%d years=%d" % [seeds.size(), years])
	quit(0)


func _light_sample_line(session: RefCounted, month: int) -> String:
	# 轻量采样：直接从世界状态读取，避免查询快照全量遍历
	var world: Variant = session.get_world_state_reference() if session.has_method("get_world_state_reference") else null
	var population := 0
	var total_progress := 0
	var max_progress := 0
	var dead := 0
	var event_count := 0
	if world != null and world.characters != null:
		population = world.characters.get_runtime_ids().size()
		for id: int in world.characters.get_runtime_ids():
			var c: Variant = world.characters.get_character(id)
			if c == null:
				continue
			if c.life_state == &"dead":
				dead += 1
				continue
			total_progress += int(c.cultivation_state.progress_to_next_realm)
			max_progress = maxi(max_progress, int(c.cultivation_state.progress_to_next_realm))
	if world != null and world.event_store != null:
		event_count = world.event_store.get_event_count()
	var avg_progress := 0.0 if population == 0 else float(total_progress) / float(maxi(1, population))
	return "%d,%d,%.0f,%d,%d,%d" % [month, population, avg_progress, max_progress, dead, event_count]


func _parse_seeds() -> Array[int]:
	var result: Array[int] = []
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("--seed="):
			result.append(int(argument.trim_prefix("--seed=")))
	if result.is_empty():
		result = DEFAULT_SEEDS.duplicate()
	return result


func _run_one_seed(seed: int, years: int) -> void:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(seed)
	if not errors.is_empty():
		print("VIBRANCY_ERROR seed=%d init: %s" % [seed, " | ".join(errors)])
		return
	var controller: Variant = RUN_CONTROLLER_SCRIPT.new(session)
	controller.set_display_speed(&"instant")
	controller.run_continuously()
	var calendar := CalendarService.new()
	if not calendar.load_default_tables().is_empty():
		print("VIBRANCY_ERROR seed=%d calendar load failed" % seed)
		return
	var target_months: int = calendar.get_month_count_before_year(years)
	var audit := AUDIT_SCRIPT.new()
	var initial_population: int = session.get_character_summaries().size()
	var sample_lines: Array[String] = []
	sample_lines.append("month,population,avg_progress,max_progress,deaths,feed_events")
	var sample_index := 0
	var target_months_done := 0
	controller.run_continuously()
	var simulation_ok := true
	while target_months_done < target_months and simulation_ok:
		for _phase: int in range(6):
			if not controller.update(0.0):
				simulation_ok = false
				break
		if not simulation_ok:
			break
		target_months_done += 1
		sample_index += 1
		if sample_index % SAMPLE_MONTHS == 0 or target_months_done == target_months:
			sample_lines.append(_light_sample_line(session, target_months_done))
	controller.pause()
	# 全量报告
	var report: Dictionary = audit.build_report(session, target_months, 3)
	var report_metrics: Dictionary = report.get("metrics", {})
	report_metrics["population_start"] = initial_population
	report["metrics"] = report_metrics
	var markdown: String = audit.format_markdown(report)
	var output_path := "user://vibrancy_seed_%d.md" % seed
	var file := FileAccess.open(output_path, FileAccess.WRITE)
	if file != null:
		file.store_string("# 世界鲜活度评估 - 种子 %d\n\n" % seed)
		file.store_string("## 演化采样曲线（每6个月）\n\n```\n%s\n```\n\n" % "\n".join(sample_lines))
		file.store_string(markdown)
		file.close()
	print("VIBRANCY_SEED_DONE seed=%d months=%d report=%s" % [seed, target_months, output_path])
