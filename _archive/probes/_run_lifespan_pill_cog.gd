extends SceneTree

# 寿元丹认知价值验证（Task #31）：抢/战触发（_wants_item）+ 掉落认知（知识+传闻）。
const CULT_PROG := preload("res://src/sim/characters/cultivation_progression_service.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const LPC := preload("res://src/sim/config/lifespan_pill_config.gd")
const NODE_DROP := preload("res://src/sim/economy/node_drop_service.gd")
const INTERACT := preload("res://src/sim/systems/phases/interaction_resolver.gd")
const PERCEPT := preload("res://src/sim/cognition/perception_service.gd")

const YEAR_TICKS: int = 365 * 1440
var _failures: Array[String] = []

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var loaded := ConfigService.new().load_default_manifest()
	if not loaded.is_success():
		_fail("配置加载失败")
		_print_and_quit()
		return
	var catalog: ConfigCatalog = loaded.catalog
	var world := WorldState.new()
	world.initialize(4818, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = preload("res://src/sim/bootstrap/world_bootstrap_service.gd").new().bootstrap(world, catalog)
	if not errors.is_empty():
		_fail("建局失败: %s" % str(errors))
		_print_and_quit()
		return
	world.sim_clock.advance_by(10)
	var character: Variant = world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	character.decision_state.foreground_job_runtime_id = 0
	character.realm_definition_id = &"realm_fetal_breath"
	character.location_runtime_id = 1  # 任意有效地点，用于传闻落点
	if character == null or character.life_state != &"alive":
		_fail("取测试角色失败")
		_print_and_quit()
		return

	var resolver: Variant = INTERACT.new(catalog)
	var node_drop: Variant = NODE_DROP.new(catalog)

	# —— 1. _wants_item：未持丹 + 未触顶 → 想要（抢/战动机成立）——
	var cap: int = LPC.cap_sim_ticks(character.realm_definition_id)
	character.cultivation_state.external_lifespan_extension_sim_ticks = 0
	var pill_item: Variant = ITEM_SCRIPT.new()
	pill_item.definition_id = &"item_lifespan_pill_immortal"
	_expect(resolver._wants_item(world, character, pill_item), "未持丹且未触顶应想要寿元丹")

	# —— 2. _wants_item：已触顶（延长达上限）→ 不想要 ——
	character.cultivation_state.external_lifespan_extension_sim_ticks = cap
	_expect(not resolver._wants_item(world, character, pill_item), "触顶后不应再想要寿元丹")
	character.cultivation_state.external_lifespan_extension_sim_ticks = 0

	# —— 3. _wants_item：已持有该丹 → 不想要 ——
	var owned: Variant = _give_pill(world, character, &"item_lifespan_pill_immortal")
	_expect(not resolver._wants_item(world, character, pill_item), "已持有该丹不应再想要")
	world.items.remove(owned.runtime_id)

	# —— 4. 掉落认知：roll 出寿元丹 → 获得者获"识得"档知识 + 地点注入"关键"传闻 ——
	character.cultivation_state.external_lifespan_extension_sim_ticks = 0
	var created: Array[Variant] = []
	var dropped: Array[String] = []
	var row: Dictionary = {
		"entry_id": "item_lifespan_pill_ward_test",
		"payload_kind": "item",
		"payload_ref": "item_lifespan_pill_ward",
		"rarity": "rare",
		"qty_min": "1",
		"qty_max": "1",
		"weight": "1",
		"drop_chance": "1.0",
	}
	node_drop._apply_drop(world, row, character, created, dropped)
	_expect(created.size() == 1, "应生成 1 个寿元丹物品")
	var level: int = character.knowledge_state.get_knowledge_level(&"item", &"item_lifespan_pill_ward")
	_expect(level == character.knowledge_state.LEVEL_KNOWN, "获得者应对该丹获得'识得'档知识，实际=%d" % level)
	var field: Variant = world.rumor_fields.get_field(int(character.location_runtime_id))
	var found_critical := false
	if field != null:
		for r: Dictionary in field.rumors:
			if String(r["event_type"]) == "lifespan_pill_dropped" and String(r["importance"]) == "critical":
				found_critical = true
	_expect(found_critical, "掉落地点应注入'关键'级寿元丹传闻")

	# —— 5. 抢/战链路：同地持有寿元丹者经 scan_storage 被识别 → 成为抢夺目标 ——
	# 构造一个同地持有仙寿丹、未与攻击者建立信任的持有者。
	var holder: Variant = world.characters.get_character_by_definition_id(&"character_gu_changfeng")
	_expect(holder != null, "应可取另一测试角色作持有者")
	holder.location_runtime_id = int(character.location_runtime_id)  # 同地
	holder.life_state = &"alive"
	var held_pill: Variant = _give_pill(world, holder, &"item_lifespan_pill_immortal")
	# 攻击者：未持丹、未触顶 → 想要
	character.cultivation_state.external_lifespan_extension_sim_ticks = 0
	# 隔离测试：清空攻击者已知人物，避免引导期既有已知持有者干扰 _plunder_need 的首命中
	character.decision_state.cognition.known_character_runtime_ids.clear()
	# 确保未建立信任（信任默认 0，跳过可信熟人）
	var percept: Variant = PERCEPT.new(catalog)
	var scan_res: Dictionary = percept.scan_storage(world, character, holder.runtime_id)
	_expect(bool(scan_res.get("detected", false)), "同地扫描应探测到持有者携带寿元丹")
	var known := false
	for kid: int in character.decision_state.cognition.known_character_runtime_ids:
		if kid == holder.runtime_id:
			known = true
	_expect(known, "扫描后持有者应被加入攻击者的已知人物")
	var need: StringName = resolver._plunder_need(world, character)
	_expect(need == &"item_lifespan_pill_immortal", "攻击者应将寿元丹列为抢夺需求，实际=%s" % String(need))

	_print_and_quit()

func _give_pill(world: Variant, character: Variant, definition_id: StringName) -> Variant:
	var pill := ITEM_SCRIPT.new()
	pill.runtime_id = world.allocate_runtime_id()
	pill.definition_id = definition_id
	pill.quantity = 1
	pill.is_stackable = true
	pill.max_stack = 99
	pill.owner_character_runtime_id = character.runtime_id
	pill.claimant_kind = &"character"
	pill.claimant_runtime_id = character.runtime_id
	world.items.add(pill)
	return pill

func _expect(value: bool, message: String) -> void:
	if not value:
		_fail(message)

func _fail(message: String) -> void:
	_failures.append(message)

func _print_and_quit() -> void:
	if _failures.is_empty():
		print("LIFESPAN_PILL_COG_OK")
		quit(0)
	else:
		print("LIFESPAN_PILL_COG_FAIL (%d):" % _failures.size())
		for f: String in _failures:
			print("  - " + f)
		quit(1)
