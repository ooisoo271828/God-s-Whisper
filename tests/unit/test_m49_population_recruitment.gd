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
	_test_dynamic_fill(failures, catalog, calendar)
	_test_emergency_floor(failures, catalog, calendar)
	_test_zero_deficit(failures, catalog, calendar)
	_test_organization_admission(failures, catalog, calendar)
	_test_population_bands(failures, catalog, calendar)
	_test_orchestrator_and_feed(failures, five_year_months)
	return failures


# 主路径：动态补齐按“目标−存活”缺口，确定性可复现。
func _test_dynamic_fill(failures: Array[String], catalog: ConfigCatalog, calendar: CalendarService) -> void:
	var a: Dictionary = _world(catalog, 4909)
	var b: Dictionary = _world(catalog, 4909)
	if not a.errors.is_empty() or not b.errors.is_empty(): failures.append("M4.9建局失败。"); return
	_kill_n(a.world, 20); _kill_n(b.world, 20)
	_trigger(a.world, calendar, 3); _trigger(b.world, calendar, 3)
	var sa := RECRUITMENT_SCRIPT.new(catalog, calendar)
	var sb := RECRUITMENT_SCRIPT.new(catalog, calendar)
	var ra: Dictionary = sa.settle_due_batches(a.world)
	var rb: Dictionary = sb.settle_due_batches(b.world)
	var ca: int = ra.get("created_character_runtime_ids", []).size()
	var cb: int = rb.get("created_character_runtime_ids", []).size()
	# 40 - 20 = 20 存活；缺口 20；补齐 60% -> 12。
	_expect_equal(failures, ca, 12, "动态补齐：存活20、缺口20、补齐60%应得12名新人。")
	_expect_equal(failures, cb, 12, "相同种子必须确定性一致。")
	_expect_equal(failures, _newcomer_canonical(a.world, ra["created_character_runtime_ids"]), _newcomer_canonical(b.world, rb["created_character_runtime_ids"]), "相同种子同一边界必须生成完全相同的新人。")
	# 存读档权威哈希一致（关键聚合：水位+动态人物进入 canonical）。
	var save := SAVE_SCRIPT.new()
	var restored: Dictionary = save.restore_from_envelope(save.create_envelope(a.world, catalog), catalog)
	_expect(failures, restored.get("errors", []).is_empty(), "补员后动态人物必须可存档恢复：%s" % str(restored.get("errors", [])))
	if restored.get("errors", []).is_empty():
		_expect_equal(failures, StateHashService.new().calculate(restored.world_state, catalog), StateHashService.new().calculate(a.world, catalog), "补员后存读档必须保持权威哈希。")


# 濒危保底：存活跌破 floor 时至少补齐 emergency_min。
func _test_emergency_floor(failures: Array[String], catalog: ConfigCatalog, calendar: CalendarService) -> void:
	var w: Dictionary = _world(catalog, 4911)
	if not w.errors.is_empty(): failures.append("M4.9建局失败。"); return
	_kill_n(w.world, 32)  # 存活 8，低于 emergency_population_floor(12)
	_trigger(w.world, calendar, 3)
	var result: Dictionary = RECRUITMENT_SCRIPT.new(catalog, calendar).settle_due_batches(w.world)
	# 缺口 32，补齐 60% -> 19.2 向上取整 20，单批上限 14；emergency_min 6 -> max(14,6)=14。
	_expect_equal(failures, result.get("created_character_runtime_ids", []).size(), 14, "濒危保底：存活8时单批应补齐至14（受单批上限约束）。")


# 零缺口：已满员则不再补员。
func _test_zero_deficit(failures: Array[String], catalog: ConfigCatalog, calendar: CalendarService) -> void:
	var w: Dictionary = _world(catalog, 4913)
	if not w.errors.is_empty(): failures.append("M4.9建局失败。"); return
	_trigger(w.world, calendar, 3)
	var result: Dictionary = RECRUITMENT_SCRIPT.new(catalog, calendar).settle_due_batches(w.world)
	_expect_equal(failures, result.get("created_character_runtime_ids", []).size(), 0, "零缺口（满员）时不得补员。")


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
	_trigger(world, calendar, 3)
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


func _test_orchestrator_and_feed(failures: Array[String], five_year_months: int) -> void:
	var session := SimulationSession.new(); var errors: Array[String] = session.initialize(4929)
	if not errors.is_empty(): failures.append("M4.9编排集成会话初始化失败。"); return
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	var calendar := CalendarService.new(); calendar.load_default_tables()
	var nine_year_months: int = calendar.get_month_count_before_year(9)
	for month: int in range(nine_year_months + 1):
		var results: Array[CommandExecutionResult] = controller.run_to_next_month_boundary()
		if results.is_empty() or not results[-1].is_accepted(): failures.append("M4.9九年编排推进失败。"); return
	_expect(failures, session.get_character_summaries().size() >= 40, "正式六阶段编排下人口不得崩塌（含死亡与动态补齐）。")
	var event_types: Array[StringName] = []
	for entry: Dictionary in session.get_world_event_feed(2000).entries: event_types.append(StringName(entry.get("event_type", "")))
	_expect(failures, event_types.has(&"recruitment_batch_completed"), "补员批次必须接入六阶段流水线并进入重要世界要闻。")
	_expect(failures, event_types.has(&"newcomer_entered_world"), "存在人口缺口时，补员必须经由流水线真实生成新人。")


func _world(catalog: ConfigCatalog, seed: int) -> Dictionary:
	var world := WorldState.new(); world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	return {"world": world, "errors": BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)}


func _kill_n(world: WorldState, n: int) -> void:
	var managers := {}
	for org_id: int in world.organizations.get_runtime_ids():
		var org: Variant = world.organizations.get_organization(org_id)
		if org != null: managers[org.manager_character_runtime_id] = true
	var killed := 0
	for rid: Variant in world.characters.get_runtime_ids():
		if killed >= n: break
		if managers.has(int(rid)): continue
		DEATH_SCRIPT.new().settle_death(world, int(rid), &"lifespan_exhausted")
		killed += 1


func _trigger(world: WorldState, calendar: CalendarService, year: int) -> void:
	world.last_recruitment_batch_absolute_year = 0
	var target: int = calendar.sim_tick_at_lunar_date(0, year, 1, false, 1)
	world.sim_clock.advance_by(target - world.absolute_sim_tick)


func _newcomer_canonical(world: WorldState, ids: Array) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for raw_id: Variant in ids: result.append(world.characters.get_character(int(raw_id)).to_canonical_dict())
	return result


func _expect(failures: Array[String], value: bool, message: String) -> void:
	if not value: failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected: failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
