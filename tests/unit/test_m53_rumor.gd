extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")
const SAVE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var context := _new_context(failures, 77)
	if context.is_empty():
		return failures
	var world: WorldState = context["world"]
	var orchestrator: RefCounted = context["orchestrator"]

	# 运行第一个月，让世界产生事件
	orchestrator.start_month()
	for _phase_index: int in range(6):
		orchestrator.run_next_phase()

	# 向宗门基地注入测试传闻（基地人物密集且稳定，确保听闻生效）
	var first_org_id: int = world.organizations.get_runtime_ids()[0]
	var first_org: Variant = world.organizations.get_organization(first_org_id)
	var location_id: int = first_org.base_location_runtime_id
	var injected_actor_id := 0
	for character_runtime_id: int in world.characters.get_runtime_ids():
		var c: Variant = world.characters.get_character(character_runtime_id)
		if c != null and c.location_runtime_id == location_id:
			injected_actor_id = character_runtime_id
			break
	var field: Variant = world.rumor_fields.get_or_create_field(location_id)
	field.add_rumor(&"test_rumor", injected_actor_id, 0, 0, world.absolute_sim_tick, &"important", "测试传闻")

	# 再跑一个月，触发人物听闻（interaction_resolver 阶段）
	orchestrator.start_month()
	for _phase_index: int in range(6):
		orchestrator.run_next_phase()

	# 验证同地点人物听到了该传闻（P3 认知重构后传闻进 info_items，kind=rumor）
	var heard_count := 0
	for character_runtime_id: int in world.characters.get_runtime_ids():
		var c: Variant = world.characters.get_character(character_runtime_id)
		if c == null:
			continue
		for info_item: Variant in c.decision_state.cognition.info_items:
			if info_item.kind != &"rumor" or info_item.topic != &"test_rumor":
				continue
			if int(info_item.subject_runtime_id) == injected_actor_id:
				heard_count += 1
				break
	_expect_true(failures, heard_count >= 1, "同地点人物应至少有一人听闻测试事件（实际%d人）。" % heard_count)

	# 传播场本身持有该传闻（可能同时有自动注入的其他事件）
	var field_rumors: Array[Dictionary] = field.get_recent_rumors()
	var has_test_rumor := false
	for rumor: Dictionary in field_rumors:
		if String(rumor.get("event_type", "")) == "test_rumor":
			has_test_rumor = true
			break
	_expect_true(failures, has_test_rumor, "传播场应持有注入的测试传闻（实际%d条）。" % field_rumors.size())

	# 存档恢复后传播场与人物见闻保持一致。
	# 路径带进程 ID 后缀：T2 全量套件单进程顺序跑，固定路径会残留/被跨套件干扰
	# （实测 T2 内 FileAccess.open 失败而单跑 PASS），进程唯一路径从根上消除。
	var catalog: ConfigCatalog = context["catalog"]
	var save_path := "user://m5_rumor_test_%d.gwsave" % OS.get_process_id()
	var save_errors: Array[String] = SAVE_SCRIPT.new().save_to_file(save_path, world, catalog)
	if not save_errors.is_empty():
		failures.append("传播场存档失败：%s" % " | ".join(save_errors))
		return failures
	var restored_result: Dictionary = SAVE_SCRIPT.new().load_from_file(save_path, catalog)
	if not (restored_result.get("errors", []) as Array).is_empty():
		failures.append("传播场读档失败：%s" % " | ".join(restored_result.get("errors", [])))
		return failures
	var restored: WorldState = restored_result["world_state"]
	if FileAccess.file_exists(save_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))
	var restored_field: Variant = restored.rumor_fields.get_field(location_id)
	_expect_true(failures, restored_field != null, "读档后应恢复传播场。")
	if restored_field != null:
		var restored_rumors: Array[Dictionary] = restored_field.get_recent_rumors()
		var restored_has_test := false
		for rumor: Dictionary in restored_rumors:
			if String(rumor.get("event_type", "")) == "test_rumor":
				restored_has_test = true
				break
		_expect_true(failures, restored_has_test, "读档后传播场应保留注入的测试传闻。")
	var hash_service := StateHashService.new()
	_expect_equal(failures, hash_service.calculate(restored, catalog), hash_service.calculate(world, catalog), "传播场读档后权威哈希必须一致。")

	var hash := hash_service.calculate(world, catalog)
	print("M5_RUMOR_TEST seed=77 heard=%d field_rumors=%d hash=%s" % [heard_count, field_rumors.size(), hash.left(16)])
	return failures


func _new_context(failures: Array[String], seed: int) -> Dictionary:
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		failures.append("M5.3配置加载失败：%s" % " | ".join(config_result.errors))
		return {}
	var catalog: ConfigCatalog = config_result.catalog
	var calendar := CalendarService.new()
	var calendar_errors: Array[String] = calendar.load_tables(catalog.get_file_path(&"calendar_years"), catalog.get_file_path(&"calendar_months"))
	if not calendar_errors.is_empty():
		failures.append("M5.3历法加载失败：%s" % " | ".join(calendar_errors))
		return {}
	var world := WorldState.new()
	world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	var bootstrap_errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not bootstrap_errors.is_empty():
		failures.append("M5.3建局失败：%s" % " | ".join(bootstrap_errors))
		return {}
	return {"calendar": calendar, "catalog": catalog, "orchestrator": ORCHESTRATOR_SCRIPT.new(world, calendar, catalog), "world": world}


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
