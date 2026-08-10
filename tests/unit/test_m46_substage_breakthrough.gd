extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const PROGRESSION_SCRIPT := preload("res://src/sim/characters/cultivation_progression_service.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const SAVE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var loaded := ConfigService.new().load_default_manifest()
	if not loaded.is_success(): return ["M4.6配置加载失败。"]
	var catalog: ConfigCatalog = loaded.catalog
	var world := WorldState.new(); world.initialize(4606, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not errors.is_empty(): return ["M4.6建局失败。"]
	var service := PROGRESSION_SCRIPT.new(catalog)
	var character: Variant = world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	_move_to_base(world, character)
	# 小阶段突破机制与具体境界阈值无关；本测试聚焦机制本身（接受/拒绝、消耗、存读档）。
	# 覆写为基准境界胎息（substage1 需求 1500，已在实现注释中确认），避免依赖未确认的高境阈值。
	character.realm_definition_id = &"realm_fetal_breath"
	character.cultivation_state.substage_index = 1
	character.cultivation_state.progress_to_next_realm = 0
	var rejected: Dictionary = service.start_substage_breakthrough(world, character.runtime_id, 0)
	_expect(failures, rejected.get("reason_code") == "substage_resources_insufficient", "缺少进度/仙炁时必须明确拒绝突破。")
	var saw_success := false; var saw_failure := false
	for attempt: int in range(24):
		character.cultivation_state.substage_index = 1
		character.cultivation_state.progress_to_next_realm = 3000
		character.cultivation_state.immortal_qi_units = 1000
		character.vital_state.health = 100; character.vital_state.injury_severity = 0
		var material: Variant = _make_material(world, character, &"item_breakthrough_pill")
		var start: Dictionary = service.start_substage_breakthrough(world, character.runtime_id, material.runtime_id)
		_expect(failures, bool(start.get("accepted", false)), "满足条件时必须建立小阶段突破 Job。")
		if not bool(start.get("accepted", false)): break
		var job: Variant = _job(character, int(start["job_runtime_id"]))
		var result: Dictionary = service.complete_growth_job(world, character, job)
		saw_success = saw_success or bool(result.get("succeeded", false))
		saw_failure = saw_failure or result.get("result_code") == &"breakthrough_failed_injured"
		job.status = &"succeeded" if bool(result.get("succeeded", false)) else &"failed"
		character.decision_state.foreground_job_runtime_id = 0
		_expect(failures, world.items.get_item(material.runtime_id) == null and character.cultivation_state.immortal_qi_units == 980, "突破无论成败都必须消耗材料与仙炁。")
		if saw_success and saw_failure: break
	_expect(failures, saw_success and saw_failure, "确定性样本必须覆盖小阶段突破成功与失败受伤。")
	character.cultivation_state.substage_index = 1; character.cultivation_state.progress_to_next_realm = 3000; character.cultivation_state.immortal_qi_units = 1000; character.vital_state.health = 100
	var pending_material: Variant = _make_material(world, character, &"item_breakthrough_pill")
	var pending: Dictionary = service.start_substage_breakthrough(world, character.runtime_id, pending_material.runtime_id)
	var save := SAVE_SCRIPT.new(); var restored: Dictionary = save.restore_from_envelope(save.create_envelope(world, catalog), catalog)
	_expect(failures, bool(pending.get("accepted", false)) and restored.get("errors", []).is_empty(), "突破中的 Job 与材料占用必须可存档恢复：%s" % str(restored.get("errors", [])))
	if restored.get("errors", []).is_empty():
		_expect(failures, StateHashService.new().calculate(world, catalog) == StateHashService.new().calculate(restored["world_state"], catalog), "突破中存读档必须保持状态哈希。")
	return failures


func _make_material(world: WorldState, character: Variant, definition_id: StringName) -> Variant:
	var item := ITEM_SCRIPT.new(); item.runtime_id = world.allocate_runtime_id(); item.definition_id = definition_id
	item.owner_character_runtime_id = character.runtime_id; item.claimant_kind = &"character"; item.claimant_runtime_id = character.runtime_id
	world.items.add(item); return item


func _move_to_base(world: WorldState, character: Variant) -> void:
	var organization: Variant = world.organizations.get_organization(character.organization_runtime_id)
	var location: Variant = world.map_state.get_location(organization.base_location_runtime_id)
	world.characters.move_character(character.runtime_id, location.runtime_id, location.cell_runtime_id)


func _job(character: Variant, runtime_id: int) -> Variant:
	for job: Variant in character.decision_state.jobs:
		if job.runtime_id == runtime_id: return job
	return null


func _expect(failures: Array[String], value: bool, message: String) -> void:
	if not value: failures.append(message)
