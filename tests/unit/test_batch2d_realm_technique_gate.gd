extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const PROGRESSION_SCRIPT := preload("res://src/sim/characters/cultivation_progression_service.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const SAVE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var loaded := ConfigService.new().load_default_manifest()
	if not loaded.is_success():
		return ["批次2D配置加载失败。"]
	var catalog: ConfigCatalog = loaded.catalog
	_test_gate_scope_and_deduplication(failures, catalog)
	_test_learning_remains_open_after_gate(failures, catalog)
	_test_used_combination_save_and_resolution(failures, catalog)
	return failures


func _test_gate_scope_and_deduplication(failures: Array[String], catalog: ConfigCatalog) -> void:
	var target := _pool_entries(catalog, &"path_chixiao_fire", &"realm_qi_refining")
	_expect(failures, _pool_entries_use_realm(target, &"realm_fetal_breath"), "胎息到练气的突破池必须使用胎息阶段功法。")
	var wrong_stage := _pool_entries(catalog, &"path_chixiao_fire", &"realm_foundation")
	var foreign_path := _pool_entries(catalog, &"path_taixu_sword", &"realm_qi_refining", true)
	var context := _new_context(catalog, 62001)
	var character: Variant = context.world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	var mastered: Array[StringName] = [target[0].chapter_id, target[1].chapter_id, target[2].chapter_id, target[0].chapter_id]
	for entry: Dictionary in wrong_stage.slice(0, 4):
		mastered.append(entry.chapter_id)
	for entry: Dictionary in foreign_path.slice(0, 4):
		mastered.append(entry.chapter_id)
	_prepare(context.world, character, mastered)
	var result: Dictionary = context.service.start_realm_breakthrough(context.world, character.runtime_id, _make_core(context.world, character).runtime_id)
	_expect(failures, result.get("reason_code") == "realm_material_or_technique_invalid", "3门目标功法即使混入重复卷章、异阶段和异道途功法，也必须拒绝突破。")

	context = _new_context(catalog, 62002)
	character = context.world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	mastered.clear()
	for entry: Dictionary in foreign_path.slice(0, 4):
		mastered.append(entry.chapter_id)
	_prepare(context.world, character, mastered)
	result = context.service.start_realm_breakthrough(context.world, character.runtime_id, _make_core(context.world, character).runtime_id)
	_expect(failures, result.get("reason_code") == "realm_material_or_technique_invalid", "其他道途阶段池的4门功法不得满足当前道途突破门槛。")


func _test_learning_remains_open_after_gate(failures: Array[String], catalog: ConfigCatalog) -> void:
	var pool := _pool_entries(catalog, &"path_chixiao_fire", &"realm_qi_refining")
	var context := _new_context(catalog, 62004)
	var character: Variant = context.world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	var mastered: Array[StringName] = []
	for index: int in range(4):
		mastered.append(pool[index].chapter_id)
	_prepare(context.world, character, mastered)
	var manual := ITEM_SCRIPT.new()
	manual.runtime_id = context.world.allocate_runtime_id()
	manual.definition_id = &"item_copied_technique_manual"
	manual.owner_character_runtime_id = character.runtime_id
	manual.claimant_kind = &"character"
	manual.claimant_runtime_id = character.runtime_id
	manual.content_chapter_ids.append(pool[4].chapter_id)
	context.world.items.add(manual)
	var study: Dictionary = context.service.start_study(context.world, character.runtime_id, manual.runtime_id, pool[4].chapter_id)
	_expect(failures, bool(study.get("accepted", false)), "掌握4门取得突破资格后，第5门当前阶段功法仍必须允许正式研读。")


func _test_used_combination_save_and_resolution(failures: Array[String], catalog: ConfigCatalog) -> void:
	var pool := _pool_entries(catalog, &"path_chixiao_fire", &"realm_qi_refining")
	var context := _new_context(catalog, 62003)
	var character: Variant = context.world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	var mastered: Array[StringName] = []
	for index: int in range(5, -1, -1):
		mastered.append(pool[index].chapter_id)
	_prepare(context.world, character, mastered)
	var start: Dictionary = context.service.start_realm_breakthrough(context.world, character.runtime_id, _make_core(context.world, character).runtime_id)
	_expect(failures, bool(start.get("accepted", false)), "掌握当前阶段池4门以上不同功法时必须允许建立突破Job。")
	if not bool(start.get("accepted", false)):
		return
	var job: Variant = _job(character, int(start["job_runtime_id"]))
	var expected: Array[String] = []
	for index: int in range(4):
		expected.append(String(pool[index].technique_id))
	_expect(failures, job.resolution_audit.get("used_technique_ids", []) == expected, "实际使用组合必须按当前阶段池顺序稳定选取前4门。")

	var save := SAVE_SCRIPT.new()
	var restored: Dictionary = save.restore_from_envelope(save.create_envelope(context.world, catalog), catalog)
	_expect(failures, restored.get("errors", []).is_empty(), "突破Job及功法组合必须可存档恢复：%s" % str(restored.get("errors", [])))
	if restored.get("errors", []).is_empty():
		var restored_character: Variant = restored.world_state.characters.get_character(character.runtime_id)
		var restored_job: Variant = _job(restored_character, job.runtime_id)
		_expect(failures, restored_job != null and restored_job.resolution_audit.get("used_technique_ids", []) == expected, "恢复后的突破Job必须保留实际使用功法组合。")
		_expect(failures, StateHashService.new().calculate(context.world, catalog) == StateHashService.new().calculate(restored.world_state, catalog), "突破中存读档必须保持状态哈希。")

	var completion: Dictionary = context.service.complete_growth_job(context.world, character, job)
	var history: Array = character.cultivation_state.progression_history
	_expect(failures, not history.is_empty() and history[-1].payload.get("used_technique_ids", []) == expected, "突破成功或失败记录必须保留实际使用功法组合。")
	var events: Array = completion.get("event_specs", [])
	_expect(failures, not events.is_empty() and events[0].payload.get("used_technique_ids", []) == expected, "普通突破结算事件必须携带实际使用功法组合。")


func _pool_entries(catalog: ConfigCatalog, path_id: StringName, target_realm_id: StringName, path_only: bool = false) -> Array[Dictionary]:
	var chapter_by_technique: Dictionary = {}
	var technique_by_id: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"technique_definitions"):
		technique_by_id[StringName(row["technique_id"])] = row
	for row: Dictionary in catalog.get_csv_rows(&"technique_chapters"):
		var technique_id := StringName(row["technique_id"])
		if not chapter_by_technique.has(technique_id):
			chapter_by_technique[technique_id] = StringName(row["chapter_id"])
	var result: Array[Dictionary] = []
	for row: Dictionary in catalog.get_csv_rows(&"stage_book_pool_entries"):
		if StringName(row["path_id"]) != path_id or StringName(row["target_realm_id"]) != target_realm_id:
			continue
		if path_only and String(row["origin"]) != "path":
			continue
		var technique_id := StringName(row["technique_id"])
		var technique: Dictionary = technique_by_id.get(technique_id, {})
		result.append({"chapter_id": StringName(chapter_by_technique[technique_id]), "realm_id": StringName(technique.get("realm_id", "")), "sort_order": int(row["sort_order"]), "technique_id": technique_id})
	result.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return int(left.sort_order) < int(right.sort_order))
	return result


func _pool_entries_use_realm(entries: Array[Dictionary], expected_realm_id: StringName) -> bool:
	if entries.size() != 10:
		return false
	for entry: Dictionary in entries:
		if StringName(entry.get("realm_id", "")) != expected_realm_id:
			return false
	return true


func _new_context(catalog: ConfigCatalog, seed: int) -> Dictionary:
	var world := WorldState.new()
	world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	return {"world": world, "service": PROGRESSION_SCRIPT.new(catalog), "errors": errors}


func _prepare(world: WorldState, character: Variant, mastered_chapters: Array[StringName]) -> void:
	character.path_definition_id = &"path_chixiao_fire"
	character.realm_definition_id = &"realm_fetal_breath"
	character.cultivation_state.substage_index = 3
	character.cultivation_state.progress_to_next_realm = 10000
	character.cultivation_state.immortal_qi_units = 1000
	character.cultivation_state.mastered_chapter_ids.assign(mastered_chapters)
	character.vital_state.health = 100
	character.vital_state.injury_severity = 0
	character.decision_state.foreground_job_runtime_id = 0
	var organization: Variant = world.organizations.get_organization(character.organization_runtime_id)
	var location: Variant = world.map_state.get_location(organization.base_location_runtime_id)
	world.characters.move_character(character.runtime_id, location.runtime_id, location.cell_runtime_id)


func _make_core(world: WorldState, character: Variant) -> Variant:
	var item := ITEM_SCRIPT.new()
	item.runtime_id = world.allocate_runtime_id()
	item.definition_id = &"item_realm_core"
	item.owner_character_runtime_id = character.runtime_id
	item.claimant_kind = &"character"
	item.claimant_runtime_id = character.runtime_id
	world.items.add(item)
	return item


func _job(character: Variant, runtime_id: int) -> Variant:
	for job: Variant in character.decision_state.jobs:
		if job.runtime_id == runtime_id:
			return job
	return null


func _expect(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)
