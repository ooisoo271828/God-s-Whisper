extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const DEATH_SCRIPT := preload("res://src/sim/characters/character_death_service.gd")
const LIFESPAN_SCRIPT := preload("res://src/sim/characters/lifespan_service.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const SAVE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var loaded := ConfigService.new().load_default_manifest()
	if not loaded.is_success(): return ["M4.8配置加载失败。"]
	var catalog: ConfigCatalog = loaded.catalog
	var world := WorldState.new(); world.initialize(4808, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not errors.is_empty(): return ["M4.8建局失败。"]
	world.sim_clock.advance_by(10)
	var character: Variant = world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	var organization: Variant = world.organizations.get_organization(character.organization_runtime_id)
	character.cultivation_state.immortal_rice_units = 7; character.cultivation_state.immortal_qi_units = 11
	var rice_before: int = int(organization.resources.get("immortal_rice_units", 0)); var qi_before: int = int(organization.resources.get("immortal_qi_units", 0))
	var owned := ITEM_SCRIPT.new(); owned.runtime_id = world.allocate_runtime_id(); owned.definition_id = &"item_spirit_stone"
	owned.quantity = 3; owned.is_stackable = true; owned.max_stack = 999; owned.owner_character_runtime_id = character.runtime_id; owned.claimant_kind = &"character"; owned.claimant_runtime_id = character.runtime_id
	world.items.add(owned)
	var death := DEATH_SCRIPT.new(); var first: Dictionary = death.settle_death(world, character.runtime_id, &"acceptance_death")
	var second: Dictionary = death.settle_death(world, character.runtime_id, &"duplicate_death")
	_expect(failures, bool(first.get("changed", false)) and not bool(second.get("changed", false)), "死亡结算必须幂等。")
	_expect(failures, character.life_state == &"dead" and character.vital_state.health == 0 and character.estate_settled, "死亡必须统一写入生命、健康和遗产状态。")
	_expect(failures, int(organization.resources["immortal_rice_units"]) == rice_before + 7 and int(organization.resources["immortal_qi_units"]) == qi_before + 11, "个人仙稻仙炁必须结算回宗门。")
	_expect(failures, owned.owner_character_runtime_id == 0 and owned.location_runtime_id == character.location_runtime_id and owned.claimant_kind == &"unowned", "个人实体物品必须掉落到死亡地点并解除权益。")
	var save := SAVE_SCRIPT.new(); var restored: Dictionary = save.restore_from_envelope(save.create_envelope(world, catalog), catalog)
	_expect(failures, restored.get("errors", []).is_empty(), "死亡、遗产和职位释放状态必须可存档恢复：%s" % str(restored.get("errors", [])))
	if restored.get("errors", []).is_empty():
		_expect(failures, StateHashService.new().calculate(world, catalog) == StateHashService.new().calculate(restored["world_state"], catalog), "死亡结算存读档必须保持状态哈希。")
	var lifespan_world := WorldState.new(); lifespan_world.initialize(4818, catalog.data_version, catalog.manifest_hash)
	errors = BOOTSTRAP_SCRIPT.new().bootstrap(lifespan_world, catalog)
	var aging: Variant = lifespan_world.characters.get_character_by_definition_id(&"character_luo_jingchen")
	aging.cultivation_state.remaining_lifespan_sim_ticks = 1; aging.cultivation_state.last_lifespan_settled_sim_tick = 0
	lifespan_world.sim_clock.advance_by(1)
	var aging_result: Dictionary = LIFESPAN_SCRIPT.new().settle(lifespan_world)
	_expect(failures, errors.is_empty() and aging.life_state == &"dead" and aging.death_cause_code == &"lifespan_exhausted" and not aging_result.get("event_specs", []).is_empty(), "寿元逐 Tick 结算到零时必须触发统一死亡事件。")
	return failures


func _expect(failures: Array[String], value: bool, message: String) -> void:
	if not value: failures.append(message)
