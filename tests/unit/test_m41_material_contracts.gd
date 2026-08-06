extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const SAVE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		return ["M4.1配置加载失败：%s" % " | ".join(config_result.errors)]
	var catalog: ConfigCatalog = config_result.catalog
	var world := WorldState.new()
	world.initialize(4101, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	_expect_true(failures, errors.is_empty(), "M4.1物质状态建局必须通过全域引用校验。")
	if not errors.is_empty():
		return failures
	_expect_equal(failures, StateHashService.STATE_HASH_SCHEMA_VERSION, "state-hash-v13", "M4补员状态必须进入当前哈希契约。")
	_expect_equal(failures, SAVE_SCRIPT.SAVE_SCHEMA_VERSION, 5, "M4补员状态必须进入当前存档契约。")
	_expect_equal(failures, world.trade_offers.size(), 0, "新世界交易报价集合应为空。")
	var character: Variant = world.characters.get_character(world.characters.get_runtime_ids()[0])
	_expect_true(failures, character.cultivation_state.substage_index > 0, "人物必须具有修炼小阶段。")
	_expect_true(failures, character.cultivation_state.remaining_lifespan_sim_ticks > 0, "人物必须具有剩余寿元。")
	var first_cell_data: Dictionary = world.map_state.to_canonical_dict()["cells"][0]
	var cell: Variant = world.map_state.get_cell(int(first_cell_data["runtime_id"]))
	_expect_true(failures, cell.storage_location_runtime_id > 0, "每格必须绑定本地仓储锚点。")
	var core: Variant = null
	for item_data: Dictionary in world.items.to_canonical_array():
		if StringName(item_data["definition_id"]) == &"item_formation_core":
			core = world.items.get_item(int(item_data["runtime_id"]))
			break
	_expect_true(failures, core != null and core.claimant_kind == &"organization", "初始阵基必须具有宗门权利归属。")
	var save_service: RefCounted = SAVE_SCRIPT.new()
	var restored: Dictionary = save_service.restore_from_envelope(save_service.create_envelope(world, catalog), catalog)
	_expect_true(failures, restored.get("errors", []).is_empty(), "M4.1权威字段必须可存档恢复。")
	if restored.get("errors", []).is_empty():
		_expect_equal(failures, StateHashService.new().calculate(restored["world_state"], catalog), StateHashService.new().calculate(world, catalog), "M4.1存读档必须保持状态哈希。")
	return failures


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
