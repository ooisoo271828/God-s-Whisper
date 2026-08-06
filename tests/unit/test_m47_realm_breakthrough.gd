extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const PROGRESSION_SCRIPT := preload("res://src/sim/characters/cultivation_progression_service.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var loaded := ConfigService.new().load_default_manifest()
	if not loaded.is_success(): return ["M4.7配置加载失败。"]
	var catalog: ConfigCatalog = loaded.catalog
	_assert_transition_pool_uses_current_realm(failures, catalog, &"path_chixiao_fire", &"realm_fetal_breath", &"realm_qi_refining")
	_assert_transition_pool_uses_current_realm(failures, catalog, &"path_chixiao_fire", &"realm_qi_refining", &"realm_foundation")
	_assert_transition_pool_uses_current_realm(failures, catalog, &"path_taixu_sword", &"realm_foundation", &"realm_zifu")
	_test_transition(failures, catalog, 4701, &"path_chixiao_fire", &"realm_fetal_breath", &"realm_qi_refining", _stage_pool_chapters(catalog, &"path_chixiao_fire", &"realm_qi_refining", 4))
	_test_transition(failures, catalog, 4702, &"path_chixiao_fire", &"realm_qi_refining", &"realm_foundation", _stage_pool_chapters(catalog, &"path_chixiao_fire", &"realm_foundation", 4))
	_test_transition(failures, catalog, 4703, &"path_taixu_sword", &"realm_foundation", &"realm_zifu", _stage_pool_chapters(catalog, &"path_taixu_sword", &"realm_zifu", 4))
	var limited: Dictionary = _new_context(catalog, 4704)
	var limited_character: Variant = limited.world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	_prepare(limited.world, limited_character, &"path_liuyun_talisman", &"realm_qi_refining", [&"chapter_liuyun_talisman_1", &"chapter_liuyun_talisman_2"])
	var limited_core: Variant = _make_core(limited.world, limited_character)
	var limited_result: Dictionary = limited.service.start_realm_breakthrough(limited.world, limited_character.runtime_id, limited_core.runtime_id)
	_expect(failures, limited_result.get("reason_code") == "realm_content_or_path_limit_reached", "道途上限必须阻止越界突破。")
	var fatal_context: Dictionary = _new_context(catalog, 4799)
	var fatal_character: Variant = fatal_context.world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	var saw_fatal := false
	for attempt: int in range(120):
		_prepare(fatal_context.world, fatal_character, &"path_taixu_sword", &"realm_foundation", _stage_pool_chapters(catalog, &"path_taixu_sword", &"realm_zifu", 4))
		var core: Variant = _make_core(fatal_context.world, fatal_character)
		var start: Dictionary = fatal_context.service.start_realm_breakthrough(fatal_context.world, fatal_character.runtime_id, core.runtime_id)
		if not bool(start.get("accepted", false)): break
		var job: Variant = _job(fatal_character, int(start["job_runtime_id"]))
		var used_technique_ids: Array = job.resolution_audit.get("used_technique_ids", []).duplicate()
		var result: Dictionary = fatal_context.service.complete_growth_job(fatal_context.world, fatal_character, job)
		if result.get("result_code") == &"realm_breakthrough_failed_fatal":
			var history: Array = fatal_character.cultivation_state.progression_history
			saw_fatal = fatal_character.life_state == &"dead" and fatal_character.estate_settled and not history.is_empty() and history[-1].payload.get("used_technique_ids", []) == used_technique_ids
			break
		job.status = &"succeeded" if bool(result.get("succeeded", false)) else &"failed"
		fatal_character.decision_state.foreground_job_runtime_id = 0
	_expect(failures, saw_fatal, "高境界突破确定性样本必须覆盖失败死亡与统一遗产结算。")
	return failures


func _test_transition(failures: Array[String], catalog: ConfigCatalog, seed: int, path_id: StringName, from_realm: StringName, to_realm: StringName, chapters: Array[StringName]) -> void:
	var context: Dictionary = _new_context(catalog, seed)
	if not context.errors.is_empty(): failures.append("M4.7建局失败。"); return
	var character: Variant = context.world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	var initial_lifespan: int = 0
	var succeeded := false
	for attempt: int in range(24):
		_prepare(context.world, character, path_id, from_realm, chapters)
		initial_lifespan = character.cultivation_state.remaining_lifespan_sim_ticks
		var core: Variant = _make_core(context.world, character)
		var start: Dictionary = context.service.start_realm_breakthrough(context.world, character.runtime_id, core.runtime_id)
		if not bool(start.get("accepted", false)): break
		var job: Variant = _job(character, int(start["job_runtime_id"]))
		var result: Dictionary = context.service.complete_growth_job(context.world, character, job)
		job.status = &"succeeded" if bool(result.get("succeeded", false)) else &"failed"
		character.decision_state.foreground_job_runtime_id = 0
		if bool(result.get("succeeded", false)):
			succeeded = character.realm_definition_id == to_realm and character.cultivation_state.substage_index == 1 and character.cultivation_state.remaining_lifespan_sim_ticks > initial_lifespan
			break
	_expect(failures, succeeded, "%s到%s必须存在可达的成功突破路径并增加寿元。" % [from_realm, to_realm])


func _new_context(catalog: ConfigCatalog, seed: int) -> Dictionary:
	var world := WorldState.new(); world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	return {"world": world, "service": PROGRESSION_SCRIPT.new(catalog), "errors": errors}


func _prepare(world: WorldState, character: Variant, path_id: StringName, realm_id: StringName, chapters: Array[StringName]) -> void:
	character.life_state = &"alive"; character.died_sim_tick = -1; character.death_cause_code = &""; character.estate_settled = false
	character.path_definition_id = path_id; character.realm_definition_id = realm_id
	character.cultivation_state.substage_index = 3; character.cultivation_state.progress_to_next_realm = 10000; character.cultivation_state.immortal_qi_units = 1000
	character.cultivation_state.mastered_chapter_ids.assign(chapters)
	character.vital_state.health = 100; character.vital_state.injury_severity = 0
	character.decision_state.foreground_job_runtime_id = 0
	var organization: Variant = world.organizations.get_organization(character.organization_runtime_id)
	var location: Variant = world.map_state.get_location(organization.base_location_runtime_id)
	world.characters.move_character(character.runtime_id, location.runtime_id, location.cell_runtime_id)


func _make_core(world: WorldState, character: Variant) -> Variant:
	var item := ITEM_SCRIPT.new(); item.runtime_id = world.allocate_runtime_id(); item.definition_id = &"item_realm_core"
	item.owner_character_runtime_id = character.runtime_id; item.claimant_kind = &"character"; item.claimant_runtime_id = character.runtime_id
	world.items.add(item); return item


func _job(character: Variant, runtime_id: int) -> Variant:
	for job: Variant in character.decision_state.jobs:
		if job.runtime_id == runtime_id: return job
	return null


func _stage_pool_chapters(catalog: ConfigCatalog, path_id: StringName, target_realm_id: StringName, count: int) -> Array[StringName]:
	var chapter_by_technique: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"technique_chapters"):
		var technique_id := StringName(row["technique_id"])
		if not chapter_by_technique.has(technique_id):
			chapter_by_technique[technique_id] = StringName(row["chapter_id"])
	var result: Array[StringName] = []
	for row: Dictionary in catalog.get_csv_rows(&"stage_book_pool_entries"):
		if StringName(row["path_id"]) != path_id or StringName(row["target_realm_id"]) != target_realm_id:
			continue
		result.append(StringName(chapter_by_technique[StringName(row["technique_id"])]))
		if result.size() >= count:
			break
	return result


func _assert_transition_pool_uses_current_realm(failures: Array[String], catalog: ConfigCatalog, path_id: StringName, current_realm_id: StringName, target_realm_id: StringName) -> void:
	var technique_by_id: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"technique_definitions"):
		technique_by_id[StringName(row["technique_id"])] = row
	var invalid: Array[String] = []
	var count: int = 0
	for row: Dictionary in catalog.get_csv_rows(&"stage_book_pool_entries"):
		if StringName(row["path_id"]) != path_id or StringName(row["target_realm_id"]) != target_realm_id:
			continue
		count += 1
		var technique: Dictionary = technique_by_id.get(StringName(row["technique_id"]), {})
		if technique.is_empty() or StringName(technique["realm_id"]) != current_realm_id:
			invalid.append(String(row["technique_id"]))
	_expect(failures, count == 10 and invalid.is_empty(), "%s到%s的突破池必须全部使用当前境界功法。" % [current_realm_id, target_realm_id])


func _expect(failures: Array[String], value: bool, message: String) -> void:
	if not value: failures.append(message)
