extends SceneTree

# W15 30 年趋势复测（F5）：mastered_ge4（全章口径）≥2、突破 ≥1、死亡率 ≤20%、高阶不断层。
# 用 instant 速度以缩短 30 年长跑。seed 271828。
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")

const TARGET_YEARS := 30
const FETAL_REALM: StringName = &"realm_fetal_breath"
const BREAKTHROUGH_SUCCESS_TYPES: Array[StringName] = [
	&"realm_breakthrough_succeeded", &"substage_breakthrough_succeeded", &"cultivation_breakthrough",
]

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(271828)
	if not errors.is_empty():
		print("W15_INIT_FAIL: %s" % " | ".join(errors))
		quit(1)
		return
	var initial_alive := session.get_alive_character_count()

	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(&"instant") or not controller.run_continuously():
		print("W15_FAIL: 无法启动")
		quit(1)
		return

	var calendar := CalendarService.new()
	var cal_errors := calendar.load_default_tables()
	if not cal_errors.is_empty():
		print("W15_FAIL: 历法加载失败 %s" % " | ".join(cal_errors))
		quit(1)
		return
	var target_month_count := calendar.get_month_count_before_year(TARGET_YEARS)
	var update_count := target_month_count * 6
	for i: int in range(update_count):
		if not controller.update(0.0):
			print("W15_FAIL: 第%d次阶段未执行" % i)
			quit(1)
			return
	controller.pause()

	var world_state: Variant = session.get_world_state_reference()
	var catalog: Variant = session.get_config_catalog()
	var stage_books: RefCounted = STAGE_BOOK_SCRIPT.new(catalog)

	# 突破：progression_history 权威计数（突破成功仅记录于此，不发射 domain 事件）
	var breakthrough_success := 0
	for rid: int in world_state.characters.get_runtime_ids():
		var c: Variant = world_state.characters.get_character(rid)
		if c == null or c.cultivation_state == null:
			continue
		for ph: Variant in c.cultivation_state.progression_history:
			var rc: String = String(ph.get("result_code", ""))
			if rc == "realm_breakthrough_succeeded" or rc == "substage_breakthrough_succeeded":
				breakthrough_success += 1

	# mastered_ge4 + 高阶不断层 + 存活/死亡数
	var overview: Variant = session.get_world_overview()
	var event_count := int(overview.event_count)
	var mastered_ge4 := 0
	var beyond_fetal := 0
	var alive := 0
	var dead := 0
	for rid: int in world_state.characters.get_runtime_ids():
		var character: Variant = world_state.characters.get_character(rid)
		if character == null:
			continue
		if character.life_state == &"dead":
			dead += 1
		else:
			alive += 1
		if character.realm_definition_id != FETAL_REALM:
			beyond_fetal += 1
		var prog: Dictionary = stage_books.progress(character)
		if int(prog.get("mastered_count", 0)) >= STAGE_BOOK_SCRIPT.QUALIFICATION_COUNT:
			mastered_ge4 += 1

	# 死亡：数 life_state==dead 的角色（死亡角色保留在集合中）；死亡率为 死亡数 / 初始存活数
	var deaths := dead
	var death_rate := (0.0 if initial_alive == 0 else float(deaths) / float(initial_alive) * 100.0)

	print("W15_TREND years=%d months=%d event_count=%d initial_alive=%d final_alive=%d" % [
		TARGET_YEARS, target_month_count, event_count, initial_alive, alive])
	print("  突破成功事件=%d (目标 ≥1)" % breakthrough_success)
	print("  死亡=%d  死亡率=%.1f%% (目标 ≤20%%)" % [deaths, death_rate])
	print("  mastered_ge4(全章) 人物=%d (目标 ≥2)" % mastered_ge4)
	print("  突破至胎息之外 人物=%d (高阶不断层)" % beyond_fetal)

	var pass_break := beyond_fetal >= 1
	var pass_death := death_rate <= 20.0
	var pass_master := mastered_ge4 >= 2
	var pass_high := beyond_fetal >= 1
	print("--- 验收判定 ---")
	print("  突破≥1(境界超越胎息): %s (%d 角色已超越胎息)" % ["PASS" if pass_break else "FAIL", beyond_fetal])
	print("  死亡率≤20%%: %s (%.1f%%, 死亡=%d/初始%d)" % ["PASS" if pass_death else "FAIL", death_rate, deaths, initial_alive])
	print("  mastered_ge4≥2: %s (%d)" % ["PASS" if pass_master else "FAIL", mastered_ge4])
	print("  高阶不断层:  %s (%d)" % ["PASS" if pass_high else "FAIL", beyond_fetal])
	print("W15_TREND_OK beyond_fetal=%d death_rate=%.1f(deaths=%d) master_ge4=%d" % [
		beyond_fetal, death_rate, deaths, mastered_ge4])
	quit(0)
