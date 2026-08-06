extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")
const PROGRESSION_SCRIPT := preload("res://src/sim/characters/cultivation_progression_service.gd")
const FILTER_SCRIPT := preload("res://src/sim/planning/strategy_legality_filter.gd")
const SCHEDULER_SCRIPT := preload("res://src/sim/systems/phases/job_scheduler.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var loaded := ConfigService.new().load_default_manifest()
	if not loaded.is_success():
		return ["批次2E配置加载失败。"]
	var catalog: ConfigCatalog = loaded.catalog
	_test_early_study_and_stage_priority(failures, catalog)
	_test_gate_choice_and_visibility(failures, catalog)
	_test_base_return_requires_real_book(failures, catalog)
	return failures


func _test_early_study_and_stage_priority(failures: Array[String], catalog: ConfigCatalog) -> void:
	var context := _context(catalog, 62501)
	var character: Variant = _prepare(context.world)
	var stage_books := STAGE_BOOK_SCRIPT.new(catalog)
	var entries: Array[Dictionary] = stage_books.current_stage_entries(character)
	var manual: Variant = _manual(context.world, character, StringName(entries[0]["chapter_id"]))
	character.cultivation_state.progress_to_next_realm = 0
	var start: Dictionary = PROGRESSION_SCRIPT.new(catalog).start_study(context.world, character.runtime_id, manual.runtime_id, StringName(entries[0]["chapter_id"]))
	_expect(failures, bool(start.get("accepted", false)), "当前境界成长全程都应允许正式研读可访问的当前阶段功法。")

	context = _context(catalog, 62502)
	character = _prepare(context.world)
	entries = STAGE_BOOK_SCRIPT.new(catalog).current_stage_entries(character)
	_manual(context.world, character, &"chapter_chixiao_flame_1")
	var stage_manual: Variant = _manual(context.world, character, StringName(entries[0]["chapter_id"]))
	var target: Dictionary = SCHEDULER_SCRIPT.new(catalog)._select_study_target(context.world, character)
	_expect(failures, int(target.get("item_runtime_id", 0)) == stage_manual.runtime_id, "调度器必须优先选择当前阶段池缺书，而不是普通兼容功法。")


func _test_gate_choice_and_visibility(failures: Array[String], catalog: ConfigCatalog) -> void:
	var context := _context(catalog, 62503)
	var character: Variant = _prepare(context.world)
	var entries: Array[Dictionary] = STAGE_BOOK_SCRIPT.new(catalog).current_stage_entries(character)
	character.cultivation_state.substage_index = 3
	character.cultivation_state.progress_to_next_realm = 8000
	for index: int in range(3):
		character.cultivation_state.mastered_chapter_ids.append(StringName(entries[index]["chapter_id"]))
	_make_core(context.world, character)
	var realm_candidate := {"plan_step_kind": "realm_breakthrough", "requires_organization": false, "strategy_id": "realm"}
	var study_candidate := {"plan_step_kind": "study_technique", "requires_organization": false, "strategy_id": "study"}
	var filter := FILTER_SCRIPT.new(catalog)
	var rejected: Dictionary = filter.filter(context.world, character, [realm_candidate])
	_expect(failures, rejected.legal.is_empty() and rejected.rejected[0].reason_code == "current_stage_techniques_insufficient", "3门时规划必须明确识别当前阶段功法不足。")
	character.cultivation_state.mastered_chapter_ids.append(StringName(entries[3]["chapter_id"]))
	_manual(context.world, character, StringName(entries[4]["chapter_id"]))
	var choices: Dictionary = filter.filter(context.world, character, [realm_candidate, study_candidate])
	_expect(failures, choices.legal.size() == 2, "达到4门后，突破与继续研读必须同时保持合法。")
	var calendar := CalendarService.new()
	_expect(failures, calendar.load_default_tables().is_empty(), "查询测试历法必须可加载。")
	var detail: Variant = QueryService.new(context.world, calendar, catalog).get_character_detail(character.runtime_id)
	_expect(failures, detail.stage_book_mastered_count == 4 and detail.stage_book_required_count == 4 and detail.stage_book_pool_total == 10, "人物详情必须显示当前阶段池4/4和池总数10。")
	_expect(failures, detail.stage_book_missing_chapter_ids.size() == 6 and detail.stage_book_blocker_code == &"breakthrough_ready", "人物详情缺失数和就绪原因必须来自共同事实。")


func _test_base_return_requires_real_book(failures: Array[String], catalog: ConfigCatalog) -> void:
	var context := _context(catalog, 62504)
	var character: Variant = _prepare(context.world)
	var organization: Variant = context.world.organizations.get_organization(character.organization_runtime_id)
	var base: Variant = context.world.map_state.get_location(organization.base_location_runtime_id)
	var route: Variant = null
	var remote_id: int = 0
	for route_id: int in base.route_runtime_ids:
		route = context.world.map_state.get_route(route_id)
		if route != null:
			remote_id = route.to_location_runtime_id if route.from_location_runtime_id == base.runtime_id else route.from_location_runtime_id
			break
	_expect(failures, route != null and remote_id > 0, "返程测试必须找到基地直达路线。")
	if route == null or remote_id <= 0:
		return
	var remote: Variant = context.world.map_state.get_location(remote_id)
	context.world.characters.move_character(character.runtime_id, remote.runtime_id, remote.cell_runtime_id)
	character.decision_state.cognition.known_location_runtime_ids.append(base.runtime_id)
	character.decision_state.cognition.known_route_runtime_ids.append(route.runtime_id)
	var entry: Dictionary = STAGE_BOOK_SCRIPT.new(catalog).current_stage_entries(character)[0]
	var manual := ITEM_SCRIPT.new()
	manual.runtime_id = context.world.allocate_runtime_id()
	manual.definition_id = &"item_copied_technique_manual"
	manual.location_runtime_id = base.runtime_id
	manual.content_chapter_ids.append(StringName(entry["chapter_id"]))
	context.world.items.add(manual)
	var candidate := {"plan_step_kind": "move_base", "requires_organization": false, "strategy_id": "return"}
	var filter := FILTER_SCRIPT.new(catalog)
	_expect(failures, filter.filter(context.world, character, [candidate]).legal.size() == 1, "外地人物知道路线且基地确有缺书时必须允许规划返程。")
	manual.location_runtime_id = remote.runtime_id
	_expect(failures, filter.filter(context.world, character, [candidate]).legal.is_empty(), "基地没有缺失实体书时不得为功法盲目返程。")


func _context(catalog: ConfigCatalog, seed: int) -> Dictionary:
	var world := WorldState.new()
	world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	return {"world": world, "errors": errors}


func _prepare(world: WorldState) -> Variant:
	var character: Variant = world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	character.path_definition_id = &"path_chixiao_fire"
	character.realm_definition_id = &"realm_fetal_breath"
	character.cultivation_state.mastered_chapter_ids.clear()
	character.decision_state.foreground_job_runtime_id = 0
	for raw_item: Dictionary in world.items.to_canonical_array():
		var item: Variant = world.items.get_item(int(raw_item["runtime_id"]))
		if not item.content_chapter_ids.is_empty():
			item.reserved_trade_runtime_id = 9_999_998
	return character


func _manual(world: WorldState, character: Variant, chapter_id: StringName) -> Variant:
	var item := ITEM_SCRIPT.new()
	item.runtime_id = world.allocate_runtime_id()
	item.definition_id = &"item_copied_technique_manual"
	item.owner_character_runtime_id = character.runtime_id
	item.claimant_kind = &"character"
	item.claimant_runtime_id = character.runtime_id
	item.content_chapter_ids.append(chapter_id)
	world.items.add(item)
	return item


func _make_core(world: WorldState, character: Variant) -> void:
	var item := ITEM_SCRIPT.new()
	item.runtime_id = world.allocate_runtime_id()
	item.definition_id = &"item_realm_core"
	item.owner_character_runtime_id = character.runtime_id
	item.claimant_kind = &"character"
	item.claimant_runtime_id = character.runtime_id
	world.items.add(item)


func _expect(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)
