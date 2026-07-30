extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const PROGRESSION_SCRIPT := preload("res://src/sim/characters/cultivation_progression_service.gd")
const SCHEDULER_SCRIPT := preload("res://src/sim/systems/phases/job_scheduler.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var loaded := ConfigService.new().load_default_manifest()
	if not loaded.is_success(): return ["M4.5配置加载失败。"]
	var catalog: ConfigCatalog = loaded.catalog
	var world := WorldState.new()
	world.initialize(4505, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not errors.is_empty(): return ["M4.5建局失败：%s" % " | ".join(errors)]
	var service := PROGRESSION_SCRIPT.new(catalog)
	var scheduler := SCHEDULER_SCRIPT.new(catalog)
	var character: Variant = world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	var manual: Variant = _find_manual(world, &"chapter_taixu_foundation_1")
	_expect(failures, character != null and manual != null, "默认世界必须有可研读人物与实体功法书。")
	if character == null or manual == null: return failures
	world.characters.move_character(character.runtime_id, manual.location_runtime_id, world.map_state.get_location(manual.location_runtime_id).cell_runtime_id)
	var start: Dictionary = service.start_study(world, character.runtime_id, manual.runtime_id, &"chapter_taixu_foundation_1")
	_expect(failures, bool(start.get("accepted", false)), "实体书研读必须建立真实 Job。")
	if bool(start.get("accepted", false)):
		var job: Variant = _job(character, int(start["job_runtime_id"]))
		_expect(failures, manual.reserved_job_runtime_id == job.runtime_id and job.workload > 0, "研读期间书籍必须被 Job 占用且消耗时间。")
		world.sim_clock.advance_by(job.workload)
		_expect(failures, scheduler.execute(world).is_empty(), "研读 Job 必须可由正式调度器按实际 Tick 结算。")
		_clear_auto_foreground(character, job.runtime_id)
		if job.status != &"succeeded":
			start = service.start_study(world, character.runtime_id, manual.runtime_id, &"chapter_taixu_foundation_1")
			job = _job(character, int(start["job_runtime_id"]))
			world.sim_clock.advance_by(job.workload)
			_expect(failures, scheduler.execute(world).is_empty(), "第二次研读也必须走正式调度器。")
			_clear_auto_foreground(character, job.runtime_id)
	_expect(failures, character.cultivation_state.mastered_chapter_ids.has(&"chapter_taixu_foundation_1"), "确定性研读必须最终掌握实际卷章。")
	var writing: Dictionary = service.start_writing(world, character.runtime_id, [&"chapter_taixu_foundation_1"] as Array[StringName])
	_expect(failures, bool(writing.get("accepted", false)), "已掌握卷章必须可发起撰写 Job。")
	if bool(writing.get("accepted", false)):
		var write_job: Variant = _job(character, int(writing["job_runtime_id"]))
		world.sim_clock.advance_by(write_job.workload)
		_expect(failures, scheduler.execute(world).is_empty(), "写书 Job 必须由正式调度器按实际 Tick 结算。")
		_clear_auto_foreground(character, write_job.runtime_id)
		var created: Variant = _find_written_manual(world, character.runtime_id)
		_expect(failures, created != null and created.content_chapter_ids == [&"chapter_taixu_foundation_1"], "写成的实体书必须携带实际卷章内容。")
	var duplicate: Dictionary = service.start_study(world, character.runtime_id, manual.runtime_id, &"chapter_taixu_foundation_1")
	_expect(failures, not bool(duplicate.get("accepted", false)) and duplicate.get("reason_code") == "chapter_already_mastered", "已掌握卷章必须被明确拒绝重复研读。")
	return failures


func _find_manual(world: WorldState, chapter_id: StringName) -> Variant:
	for data: Dictionary in world.items.to_canonical_array():
		var item: Variant = world.items.get_item(int(data["runtime_id"]))
		if item.content_chapter_ids.has(chapter_id): return item
	return null


func _job(character: Variant, runtime_id: int) -> Variant:
	for job: Variant in character.decision_state.jobs:
		if job.runtime_id == runtime_id: return job
	return null


func _find_written_manual(world: WorldState, owner_character_runtime_id: int) -> Variant:
	for item: Variant in world.items.get_items_owned_by(owner_character_runtime_id):
		if item.definition_id == &"item_copied_technique_manual": return item
	return null


func _clear_auto_foreground(character: Variant, completed_job_runtime_id: int) -> void:
	var foreground_id: int = character.decision_state.foreground_job_runtime_id
	if foreground_id <= 0 or foreground_id == completed_job_runtime_id: return
	var foreground: Variant = _job(character, foreground_id)
	if foreground != null and foreground.status in [&"scheduled", &"running"]:
		foreground.status = &"cancelled"
		foreground.result_code = &"acceptance_cleanup"
	character.decision_state.foreground_job_runtime_id = 0


func _expect(failures: Array[String], value: bool, message: String) -> void:
	if not value: failures.append(message)
