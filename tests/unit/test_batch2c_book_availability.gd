extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const PROGRESSION_SCRIPT := preload("res://src/sim/characters/cultivation_progression_service.gd")
const SCHEDULER_SCRIPT := preload("res://src/sim/systems/phases/job_scheduler.gd")
const FILTER_SCRIPT := preload("res://src/sim/planning/strategy_legality_filter.gd")
const ASSET_TRANSFER_SCRIPT := preload("res://src/sim/economy/asset_transfer_service.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var loaded := ConfigService.new().load_default_manifest()
	if not loaded.is_success(): return ["2C配置加载失败。"]
	var catalog: ConfigCatalog = loaded.catalog
	var world := WorldState.new()
	world.initialize(2_300_001, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not errors.is_empty(): return ["2C建局失败：%s" % " | ".join(errors)]

	var character: Variant = world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	var manual: Variant = _find_manual(world, &"chapter_taixu_foundation_1")
	_expect(failures, character != null and manual != null, "默认世界必须包含测试人物和实体功法书。")
	if character == null or manual == null: return failures
	_assert_batch2_books_are_physical_not_mastered(failures, world)
	character.cultivation_state.progress_to_next_realm = 4000

	var compatible_manuals: Array[Variant] = _find_manuals(world, &"chapter_taixu_foundation_1")
	var remote_location_id := _find_remote_location(world, character)
	_expect(failures, remote_location_id > 0, "测试必须找到人物当前地点以外的地点。")
	if remote_location_id <= 0: return failures
	var transfer := ASSET_TRANSFER_SCRIPT.new(catalog)
	for item: Variant in compatible_manuals:
		_expect(failures, bool(transfer.transfer_custody(world, item.runtime_id, &"location", remote_location_id).get("accepted", false)), "兼容功法书必须可移至远处搭建前置状态。")
	# 隔离测试目标：其他功法书暂时处于交易预留状态，避免它们影响目标书的远/近判定。
	for raw_item: Dictionary in world.items.to_canonical_array():
		var other_item: Variant = world.items.get_item(int(raw_item["runtime_id"]))
		if other_item.runtime_id != manual.runtime_id and not other_item.content_chapter_ids.is_empty():
			other_item.reserved_trade_runtime_id = 9_999_999

	var candidate := {
		"plan_step_kind": "study_technique",
		"requires_organization": false,
		"strategy_id": "strategy_study_technique",
	}
	var filter := FILTER_SCRIPT.new(catalog)
	_expect(failures, filter.filter(world, character, [candidate])["legal"].is_empty(), "远处且未持有的书不得让研读策略合法。")
	var progression := PROGRESSION_SCRIPT.new(catalog)
	var remote_start: Dictionary = progression.start_study(world, character.runtime_id, manual.runtime_id, &"chapter_taixu_foundation_1")
	_expect(failures, not bool(remote_start.get("accepted", false)), "正式研读入口必须拒绝远处功法书。")

	_expect(failures, bool(transfer.transfer_custody(world, manual.runtime_id, &"location", character.location_runtime_id).get("accepted", false)), "同一本书必须可置于人物当前地点。")
	_expect(failures, filter.filter(world, character, [candidate])["legal"].size() == 1, "同地点实体书必须让研读策略合法。")

	var container := ITEM_SCRIPT.new()
	container.runtime_id = world.allocate_runtime_id()
	container.definition_id = &"item_storage_bag"
	container.owner_character_runtime_id = character.runtime_id
	container.claimant_kind = &"character"
	container.claimant_runtime_id = character.runtime_id
	container.container_capacity = 20
	container.created_sim_tick = world.absolute_sim_tick
	_expect(failures, world.items.add(container), "测试储物袋必须加入世界。")
	_expect(failures, bool(transfer.transfer_custody(world, manual.runtime_id, &"character", character.runtime_id, &"character", character.runtime_id).get("accepted", false)), "功法书必须可转交人物保管。")
	_expect(failures, bool(transfer.put_in_container(world, manual.runtime_id, container.runtime_id).get("accepted", false)), "功法书必须可放入人物持有的容器。")
	_expect(failures, filter.filter(world, character, [candidate])["legal"].size() == 1, "人物持有容器内的书必须可研读。")

	var scheduler := SCHEDULER_SCRIPT.new(catalog)
	var target: Dictionary = scheduler._select_study_target(world, character)
	_expect(failures, int(target.get("item_runtime_id", 0)) == manual.runtime_id and StringName(target.get("chapter_id", "")) == &"chapter_taixu_foundation_1", "调度器必须按相同访问语义选中实体书卷章。")
	var attempts := 0
	while attempts < 3 and not character.cultivation_state.mastered_chapter_ids.has(&"chapter_taixu_foundation_1"):
		var start: Dictionary = progression.start_study(world, character.runtime_id, manual.runtime_id, &"chapter_taixu_foundation_1")
		_expect(failures, bool(start.get("accepted", false)), "调度器选中的目标必须能通过正式入口开始研读。")
		if not bool(start.get("accepted", false)): break
		var job: Variant = _find_job(character, int(start["job_runtime_id"]))
		_expect(failures, filter.filter(world, character, [candidate])["legal"].size() == 1, "人物自己的研读 Job 预留书籍时，既有策略必须保持合法。")
		world.sim_clock.advance_by(job.workload)
		_expect(failures, scheduler.execute(world).is_empty(), "研读 Job 必须由正式调度器结算。")
		_clear_auto_foreground(character, job.runtime_id)
		attempts += 1
	_expect(failures, character.cultivation_state.mastered_chapter_ids.has(&"chapter_taixu_foundation_1"), "功法卷章必须经正式耗时研读后才掌握。")
	return failures


func _assert_batch2_books_are_physical_not_mastered(failures: Array[String], world: WorldState) -> void:
	var count := 0
	var any_mastered := false
	for raw_item: Dictionary in world.items.to_canonical_array():
		var item: Variant = world.items.get_item(int(raw_item["runtime_id"]))
		if not String(item.definition_id).begins_with("item_book_b2_"): continue
		count += 1
		_expect(failures, item.location_runtime_id > 0 and item.owner_character_runtime_id == 0 and item.container_item_runtime_id == 0, "批次2B功法书必须以地点中的实体物品出现。")
		for character_id: int in world.characters.get_runtime_ids():
			var candidate: Variant = world.characters.get_character(character_id)
			for chapter_id: StringName in item.content_chapter_ids:
				if candidate.cultivation_state.mastered_chapter_ids.has(chapter_id): any_mastered = true
	_expect(failures, count == 124, "默认建局必须生成124本批次2B实体功法书。")
	_expect(failures, not any_mastered, "设计数据和建局实体书不得自动授予卷章掌握。")


func _find_manual(world: WorldState, chapter_id: StringName) -> Variant:
	var manuals := _find_manuals(world, chapter_id)
	return null if manuals.is_empty() else manuals[0]


func _find_manuals(world: WorldState, chapter_id: StringName) -> Array[Variant]:
	var result: Array[Variant] = []
	for raw_item: Dictionary in world.items.to_canonical_array():
		var item: Variant = world.items.get_item(int(raw_item["runtime_id"]))
		if item.content_chapter_ids.has(chapter_id): result.append(item)
	return result


func _find_remote_location(world: WorldState, character: Variant) -> int:
	for character_id: int in world.characters.get_runtime_ids():
		var other: Variant = world.characters.get_character(character_id)
		if other != null and other.location_runtime_id != character.location_runtime_id: return other.location_runtime_id
	return 0


func _find_job(character: Variant, runtime_id: int) -> Variant:
	for job: Variant in character.decision_state.jobs:
		if job.runtime_id == runtime_id: return job
	return null


func _clear_auto_foreground(character: Variant, completed_job_runtime_id: int) -> void:
	var foreground_id: int = character.decision_state.foreground_job_runtime_id
	if foreground_id <= 0 or foreground_id == completed_job_runtime_id: return
	var foreground: Variant = _find_job(character, foreground_id)
	if foreground != null and foreground.status in [&"scheduled", &"running"]:
		foreground.status = &"cancelled"
		foreground.result_code = &"acceptance_cleanup"
	character.decision_state.foreground_job_runtime_id = 0


func _expect(failures: Array[String], value: bool, message: String) -> void:
	if not value: failures.append(message)
