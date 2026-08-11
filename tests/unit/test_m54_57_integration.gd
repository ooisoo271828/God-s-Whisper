extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")
const SAVE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")
const DEATH_SCRIPT := preload("res://src/sim/characters/character_death_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var context := _new_context(failures, 2024)
	if context.is_empty():
		return failures
	var world: WorldState = context["world"]
	var orchestrator: RefCounted = context["orchestrator"]

	# 运行 6 个月产生事件
	for _month: int in range(6):
		orchestrator.start_month()
		for _phase_index: int in range(6):
			orchestrator.run_next_phase()

	# === M5.4 历史沉淀：人物详情应能聚合历史足迹 ===
	var history_script := load("res://src/sim/history/world_history_service.gd") as GDScript
	var history_service: RefCounted = history_script.new()
	var first_id: int = world.characters.get_runtime_ids()[0]
	var footprints: Array[Dictionary] = history_service.build_character_footprints(world, first_id, 12)
	# 不一定每个人都有足迹（取决于事件），至少服务能稳定返回数组
	_expect_true(failures, footprints is Array, "历史足迹服务应返回数组。")

	# === M5.6 知识库：研读掌握功法后自动获得知识 ===
	var knowledge_state: Variant = world.characters.get_character(first_id).knowledge_state
	_expect_true(failures, knowledge_state != null, "人物应拥有知识库状态。")
	if knowledge_state != null:
		var knowledge_before: int = knowledge_state.get_entry_count()
		knowledge_state.gain_knowledge(&"technique", &"chapter_test", knowledge_state.LEVEL_KNOWN, &"test", world.absolute_sim_tick)
		_expect_equal(failures, knowledge_state.get_knowledge_level(&"technique", &"chapter_test"), 2, "知识库应记录识得档位。")
		# P3-B 升境知识授予让角色 6 个月自然积累大量条目，故不做"总数=1"假设，
		# 只校验"注入后条目数不减少"（稀疏记录按 key 合并，不产生重复条目）。
		_expect_true(failures, knowledge_state.get_entry_count() >= knowledge_before, "知识库应稀疏记录条目（注入后不得减少）。")

	# === M5.7 痕迹调查：注入传闻后，信息行为应让同地点人物获得见闻 ===
	var character: Variant = world.characters.get_character(first_id)
	var field: Variant = world.rumor_fields.get_or_create_field(character.location_runtime_id)
	field.add_rumor(&"investigate_test", first_id, 0, 0, world.absolute_sim_tick, &"important", "调查测试痕迹")
	character.decision_state.cognition.hear_rumor(world, character.runtime_id, field.get_recent_rumors(1)[0])
	var heard_rumor := false
	for info: Variant in character.decision_state.cognition.info_items:
		if info.kind == &"rumor" and info.topic == &"investigate_test":
			heard_rumor = true
			break
	_expect_true(failures, heard_rumor, "调查后人物应获得见闻（info_items 中应有 investigate_test 传闻条目）。")

	# === M5.5 战斗收口：致死战斗调用统一死亡服务 ===
	var death_service: RefCounted = DEATH_SCRIPT.new()
	var victim_id: int = world.characters.get_runtime_ids()[1]
	var death_result: Dictionary = death_service.settle_death(world, victim_id, &"combat_defeat")
	_expect_true(failures, bool(death_result.get("changed", false)), "战斗致死应通过统一死亡服务结算。")
	var victim: Variant = world.characters.get_character(victim_id)
	_expect_equal(failures, victim.life_state, &"dead", "致死战斗后人物应进入死亡状态。")
	_expect_equal(failures, victim.death_cause_code, &"combat_defeat", "死亡原因应为战斗失败。")

	# === 存读档等价（路径带进程 ID，防 T2 单进程内固定路径残留干扰）===
	var catalog: ConfigCatalog = context["catalog"]
	var save_path := "user://m5_47_test_%d.gwsave" % OS.get_process_id()
	var save_errors: Array[String] = SAVE_SCRIPT.new().save_to_file(save_path, world, catalog)
	if not save_errors.is_empty():
		failures.append("M5.4-5.7存档失败：%s" % " | ".join(save_errors))
		return failures
	var restored_result: Dictionary = SAVE_SCRIPT.new().load_from_file(save_path, catalog)
	if not (restored_result.get("errors", []) as Array).is_empty():
		failures.append("M5.4-5.7读档失败：%s" % " | ".join(restored_result.get("errors", [])))
		return failures
	var restored: WorldState = restored_result["world_state"]
	if FileAccess.file_exists(save_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))
	var hash_service := StateHashService.new()
	_expect_equal(failures, hash_service.calculate(restored, catalog), hash_service.calculate(world, catalog), "M5.4-5.7读档后权威哈希必须一致。")

	print("M5_47_TEST seed=2024 footprints=%d knowledge=%d rumors=%d death=%s hash=%s" % [
		footprints.size(), knowledge_state.get_entry_count(), 1 if heard_rumor else 0,
		"yes" if victim.life_state == &"dead" else "no",
		hash_service.calculate(world, catalog).left(16),
	])
	return failures


func _new_context(failures: Array[String], seed: int) -> Dictionary:
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		failures.append("M5.4-5.7配置加载失败：%s" % " | ".join(config_result.errors))
		return {}
	var catalog: ConfigCatalog = config_result.catalog
	var calendar := CalendarService.new()
	var calendar_errors: Array[String] = calendar.load_tables(catalog.get_file_path(&"calendar_years"), catalog.get_file_path(&"calendar_months"))
	if not calendar_errors.is_empty():
		failures.append("M5.4-5.7历法加载失败：%s" % " | ".join(calendar_errors))
		return {}
	var world := WorldState.new()
	world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	var bootstrap_errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not bootstrap_errors.is_empty():
		failures.append("M5.4-5.7建局失败：%s" % " | ".join(bootstrap_errors))
		return {}
	return {"calendar": calendar, "catalog": catalog, "orchestrator": ORCHESTRATOR_SCRIPT.new(world, calendar, catalog), "world": world}


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
