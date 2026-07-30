extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const RECRUITMENT_SCRIPT := preload("res://src/sim/characters/population_recruitment_service.gd")
const DEATH_SCRIPT := preload("res://src/sim/characters/character_death_service.gd")
const SAVE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var loaded := ConfigService.new().load_default_manifest()
	if not loaded.is_success(): return ["M4.9配置加载失败：%s" % " | ".join(loaded.errors)]
	var catalog: ConfigCatalog = loaded.catalog
	var calendar := CalendarService.new(); var calendar_errors: Array[String] = calendar.load_default_tables()
	if not calendar_errors.is_empty(): return ["M4.9历法加载失败。"]
	var five_year_months: int = calendar.get_month_count_before_year(5)
	_expect_equal(failures, five_year_months, 62, "首次补员边界必须来自真实历法五年，而非固定60个月。")
	var first: Dictionary = _world(catalog, 4909)
	var second: Dictionary = _world(catalog, 4909)
	if not first.errors.is_empty() or not second.errors.is_empty(): return ["M4.9建局失败。"]
	var before_count: int = first.world.characters.get_count()
	_advance_to_year(first.world, calendar, 5)
	_advance_to_year(second.world, calendar, 5)
	var first_service := RECRUITMENT_SCRIPT.new(catalog, calendar)
	var second_service := RECRUITMENT_SCRIPT.new(catalog, calendar)
	var first_result: Dictionary = first_service.settle_due_batches(first.world)
	var second_result: Dictionary = second_service.settle_due_batches(second.world)
	var first_ids: Array = first_result.get("created_character_runtime_ids", [])
	var second_ids: Array = second_result.get("created_character_runtime_ids", [])
	_expect(failures, first_ids.size() >= 1 and first_ids.size() <= 2, "32—48人口档每五年只能缓慢生成1—2名新人。")
	_expect_equal(failures, first.world.characters.get_count(), before_count + first_ids.size(), "补员必须进入人物权威集合。")
	_expect_equal(failures, first.world.last_recruitment_batch_absolute_year, 5, "补员水位必须记录已结算绝对年份。")
	_expect_equal(failures, first.world.recruitment_batch_count, 1, "五年边界只能结算一个批次。")
	_expect_equal(failures, _newcomer_canonical(first.world, first_ids), _newcomer_canonical(second.world, second_ids), "相同种子同一五年边界必须生成完全相同的新人。")
	var repeated: Dictionary = first_service.settle_due_batches(first.world)
	_expect(failures, repeated.get("created_character_runtime_ids", []).is_empty() and first.world.characters.get_count() == before_count + first_ids.size(), "同一边界重复调用不得重复补员。")
	for raw_id: Variant in first_ids:
		var newcomer: Variant = first.world.characters.get_character(int(raw_id))
		_expect(failures, newcomer != null and newcomer.realm_definition_id == &"realm_fetal_breath" and newcomer.cultivation_state.remaining_lifespan_sim_ticks > 0, "新人必须具有稳定身份、年龄、胎息境界和剩余寿元。")
		_expect(failures, newcomer.organization_runtime_id == 0, "默认世界宗门无可接纳缺口时，新人必须允许以无组织身份进入。")
	var save := SAVE_SCRIPT.new(); var restored: Dictionary = save.restore_from_envelope(save.create_envelope(first.world, catalog), catalog)
	_expect(failures, restored.get("errors", []).is_empty(), "补员水位与动态人物必须可存档恢复：%s" % str(restored.get("errors", [])))
	if restored.get("errors", []).is_empty():
		_expect_equal(failures, StateHashService.new().calculate(restored.world_state, catalog), StateHashService.new().calculate(first.world, catalog), "补员后存读档必须保持权威哈希。")
	_test_organization_admission(failures, catalog, calendar)
	_test_population_bands(failures, catalog, calendar)
	_test_orchestrator_and_feed(failures, five_year_months)
	return failures


func _test_organization_admission(failures: Array[String], catalog: ConfigCatalog, calendar: CalendarService) -> void:
	var context: Dictionary = _world(catalog, 4919)
	var world: WorldState = context.world
	var taiheng: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var removed_member: Variant = null
	for member_id: int in taiheng.member_character_runtime_ids:
		if member_id != taiheng.manager_character_runtime_id:
			removed_member = world.characters.get_character(member_id); break
	DEATH_SCRIPT.new().settle_death(world, removed_member.runtime_id, &"acceptance_population_gap")
	taiheng.resources["immortal_rice_units"] = 100; taiheng.resources["immortal_qi_units"] = 100
	_advance_to_year(world, calendar, 5)
	var result: Dictionary = RECRUITMENT_SCRIPT.new(catalog, calendar).settle_due_batches(world)
	var joined: Variant = null
	for raw_id: Variant in result.get("created_character_runtime_ids", []):
		var newcomer: Variant = world.characters.get_character(int(raw_id))
		if newcomer.organization_runtime_id == taiheng.runtime_id: joined = newcomer; break
	_expect(failures, joined != null, "存在成员缺口、资源、管理者和实体功法书时，宗门必须能真实吸纳新人。")
	if joined != null:
		_expect(failures, taiheng.member_character_runtime_ids.has(joined.runtime_id) and joined.location_runtime_id == taiheng.base_location_runtime_id, "投奔必须同步人物归属、宗门成员索引和基地位置。")
		var assigned_item: Variant = world.items.get_item(joined.cultivation_state.assigned_inheritance_item_runtime_id)
		_expect(failures, assigned_item != null and assigned_item.content_chapter_ids.has(joined.cultivation_state.assigned_inheritance_chapter_id) and joined.cultivation_state.mastered_chapter_ids.is_empty(), "首次传承必须引用本宗实体书卷章，但不得绕过研读直接掌握。")
		_expect(failures, int(taiheng.resources["immortal_rice_units"]) == 90 and int(taiheng.resources["immortal_qi_units"]) == 95, "组织吸纳必须消费配置化接引资源。")
	var event_types: Array[StringName] = []
	for event_spec: Dictionary in result.get("event_specs", []): event_types.append(StringName(event_spec["event_type"]))
	_expect(failures, event_types.has(&"newcomer_entered_world") and event_types.has(&"newcomer_joined_organization") and event_types.has(&"technique_inheritance_assigned"), "进入、投奔和首次传承必须分别留下事件。")


func _test_population_bands(failures: Array[String], catalog: ConfigCatalog, calendar: CalendarService) -> void:
	var service := RECRUITMENT_SCRIPT.new(catalog, calendar)
	_expect_equal(failures, service._population_band(31), "low", "31人及以下必须使用低人口档。")
	_expect_equal(failures, service._population_band(32), "stable", "32人必须进入稳定人口档。")
	_expect_equal(failures, service._population_band(48), "stable", "48人仍应处于稳定人口档。")
	_expect_equal(failures, service._population_band(49), "high", "49人以上必须进入高人口负反馈档。")
	var rules: Array[Dictionary] = catalog.get_csv_rows(&"recruitment_rules")
	_expect(failures, int(rules[0]["low_max_newcomers"]) < 32 and int(rules[0]["high_max_newcomers"]) == 0, "低人口档不得瞬间补满，高人口档不得继续固定大量补员。")


func _test_orchestrator_and_feed(failures: Array[String], five_year_months: int) -> void:
	var session := SimulationSession.new(); var errors: Array[String] = session.initialize(4929)
	if not errors.is_empty(): failures.append("M4.9编排集成会话初始化失败。"); return
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	for month: int in range(five_year_months + 1):
		var results: Array[CommandExecutionResult] = controller.run_to_next_month_boundary()
		if results.is_empty() or not results[-1].is_accepted(): failures.append("M4.9五年编排推进失败。"); return
	_expect(failures, session.get_character_summaries().size() > 40, "正式六阶段编排必须在真实五年边界执行补员。")
	var event_types: Array[StringName] = []
	for entry: Dictionary in session.get_world_event_feed(1000).entries: event_types.append(StringName(entry.get("event_type", "")))
	_expect(failures, event_types.has(&"recruitment_batch_completed") and event_types.has(&"newcomer_entered_world"), "补员批次与新人进入必须进入重要世界要闻。")


func _world(catalog: ConfigCatalog, seed: int) -> Dictionary:
	var world := WorldState.new(); world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	return {"world": world, "errors": BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)}


func _advance_to_year(world: WorldState, calendar: CalendarService, year_index: int) -> void:
	var target: int = calendar.sim_tick_at_lunar_date(0, year_index, 1, false, 1)
	world.sim_clock.advance_by(target - world.absolute_sim_tick)


func _newcomer_canonical(world: WorldState, ids: Array) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for raw_id: Variant in ids: result.append(world.characters.get_character(int(raw_id)).to_canonical_dict())
	return result


func _expect(failures: Array[String], value: bool, message: String) -> void:
	if not value: failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected: failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
