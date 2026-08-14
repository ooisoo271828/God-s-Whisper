class_name CultivationProgressionService
extends RefCounted

const DETERMINISTIC_SORT := preload("res://src/sim/ordering/deterministic_sort.gd")

const JOB_SCRIPT := preload("res://src/sim/state/characters/character_job_state.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const DEATH_SCRIPT := preload("res://src/sim/characters/character_death_service.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")
const COMBAT_STATE_SERVICE_SCRIPT := preload("res://src/sim/combat/combat_state_service.gd")
const REALM_CATALOG_KNOWLEDGE_SCRIPT := preload("res://src/sim/characters/realm_catalog_knowledge_service.gd")
const LIFESPAN_PILL_CONFIG := preload("res://src/sim/config/lifespan_pill_config.gd")
const MATERIAL_REALM_MAP := preload("res://src/sim/config/material_realm_map.gd")
const DAY_TICKS: int = 1440
# 2026-08-12 缺陷#3：小境突破灵石消耗（0→1 / 1→2 / 2→3），与掉落池灵石产出构成经济闭环。
const SUBSTAGE_STONE_COST: Array[int] = [20, 30, 40]
# W5：研读耗仙稻 3/次（成功/失败都扣；于创建 job 时扣除，不足则拒绝；轻负担、经济流转出入口）。
const STUDY_RICE_COST: int = 3
# S7 功法传播门槛：抄书 CD 与仙稻消耗按书境界（index=realm rank：胎息1/练气2/筑基3/紫府4/化神+≥5）。
const WRITE_COOLDOWN_MONTHS_BY_RANK: Array[int] = [0, 2, 4, 6, 9, 12]
const WRITE_RICE_COST_BY_RANK: Array[int] = [0, 20, 60, 150, 400, 1000]

var _technique_by_chapter: Dictionary = {}
var _technique_by_id: Dictionary = {}
var _realm_rank: Dictionary = {}
var _realm_by_rank: Dictionary = {}
var _path_max_rank: Dictionary = {}
var _item_definitions: Dictionary = {}
var _realm_catalog_knowledge: RefCounted
var _stage_books: RefCounted
var _death: RefCounted
var _combat_state: RefCounted
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	_death = DEATH_SCRIPT.new()
	_stage_books = STAGE_BOOK_SCRIPT.new(catalog)
	_combat_state = COMBAT_STATE_SERVICE_SCRIPT.new(catalog)
	if catalog == null:
		_errors.append("成长服务缺少配置目录。")
		return
	for row: Dictionary in catalog.get_csv_rows(&"technique_definitions"):
		_technique_by_id[StringName(row["technique_id"])] = row
	for row: Dictionary in catalog.get_csv_rows(&"technique_chapters"):
		_technique_by_chapter[StringName(row["chapter_id"])] = _technique_by_id.get(StringName(row["technique_id"]), {})
	for row: Dictionary in catalog.get_csv_rows(&"realms"):
		_realm_rank[StringName(row["realm_id"])] = int(row["rank"])
		_realm_by_rank[int(row["rank"])] = StringName(row["realm_id"])
	for row: Dictionary in catalog.get_csv_rows(&"paths"):
		_path_max_rank[StringName(row["path_id"])] = int(_realm_rank.get(StringName(row["max_realm_id"]), 0))
	for row: Dictionary in catalog.get_csv_rows(&"item_definitions"):
		_item_definitions[StringName(row["item_id"])] = row
	_realm_catalog_knowledge = REALM_CATALOG_KNOWLEDGE_SCRIPT.new(catalog)
	_errors.append_array(_realm_catalog_knowledge.get_errors())


func get_errors() -> Array[String]:
	return _errors.duplicate()


func start_study(world_state: WorldState, character_runtime_id: int, item_runtime_id: int, chapter_id: StringName) -> Dictionary:
	var character: Variant = _available_character(world_state, character_runtime_id)
	var item: Variant = world_state.items.get_item(item_runtime_id)
	var technique: Dictionary = _technique_by_chapter.get(chapter_id, {})
	if character == null or item == null or technique.is_empty():
		return _rejected("study_subject_missing")
	if item.reserved_job_runtime_id > 0 or not item.content_chapter_ids.has(chapter_id) or not _item_accessible(world_state, character, item):
		return _rejected("book_not_accessible_or_chapter_missing")
	if character.cultivation_state.mastered_chapter_ids.has(chapter_id):
		return _rejected("chapter_already_mastered")
	if not _technique_compatible(character, technique):
		return _rejected("path_or_realm_incompatible")
	# W5（A3/C4，0.3 联动）：研读耗仙稻校验——不足则拒绝（与研习议题生成条件严格一致）。
	if character.cultivation_state.immortal_rice_units < STUDY_RICE_COST:
		return _rejected("rice_insufficient")
	var job: Variant = _start_job(world_state, character, &"study_technique", 10 * DAY_TICKS)
	job.target_item_runtime_id = item.runtime_id
	job.target_chapter_ids.append(chapter_id)
	item.reserved_job_runtime_id = job.runtime_id
	# W5：仙稻于创建 job 时扣除，成功/失败都扣（轻负担、经济流转出入口）；扣除前已校验充足。
	character.cultivation_state.immortal_rice_units -= STUDY_RICE_COST
	return {"accepted": true, "job_runtime_id": job.runtime_id, "errors": [] as Array[String]}


func start_writing(world_state: WorldState, character_runtime_id: int, chapter_ids: Array[StringName]) -> Dictionary:
	var character: Variant = _available_character(world_state, character_runtime_id)
	if character == null or chapter_ids.is_empty():
		return _rejected("writer_or_chapters_missing")
	var seen: Dictionary = {}
	for chapter_id: StringName in chapter_ids:
		if seen.has(chapter_id) or not character.cultivation_state.mastered_chapter_ids.has(chapter_id):
			return _rejected("writer_has_not_mastered_chapter")
		seen[chapter_id] = true
	# S7 功法传播门槛：抄书 CD + 仙稻消耗按书境界（功法是重资产，不能无限印刷）。
	var write_rank: int = _chapter_realm_rank(chapter_ids[0])
	if write_rank <= 0:
		return _rejected("writer_book_realm_unknown")
	var cooldown_months: int = WRITE_COOLDOWN_MONTHS_BY_RANK[mini(write_rank, WRITE_COOLDOWN_MONTHS_BY_RANK.size() - 1)]
	var since_last_write: int = world_state.absolute_sim_tick - character.cultivation_state.last_technique_write_sim_tick
	if character.cultivation_state.last_technique_write_sim_tick >= 0 and since_last_write < cooldown_months * 30 * DAY_TICKS:
		return _rejected("writer_write_cooldown_active")
	var rice_cost: int = WRITE_RICE_COST_BY_RANK[mini(write_rank, WRITE_RICE_COST_BY_RANK.size() - 1)]
	if character.cultivation_state.immortal_rice_units < rice_cost:
		return _rejected("writer_immortal_rice_insufficient")
	var job: Variant = _start_job(world_state, character, &"write_technique", chapter_ids.size() * 15 * DAY_TICKS)
	job.target_chapter_ids.assign(chapter_ids)
	# 仙稻于创建 job 时扣除（同 W5 研读口径），并记录抄书时刻以启动 CD。
	character.cultivation_state.immortal_rice_units -= rice_cost
	character.cultivation_state.last_technique_write_sim_tick = world_state.absolute_sim_tick
	character.cultivation_state.state_version += 1
	return {"accepted": true, "job_runtime_id": job.runtime_id, "errors": [] as Array[String]}


# S7：书→境界 rank 判定（chapter → technique.realm_id → realms.rank）。
func _chapter_realm_rank(chapter_id: StringName) -> int:
	var technique: Dictionary = _technique_by_chapter.get(chapter_id, {})
	if technique.is_empty():
		return 0
	return int(_realm_rank.get(StringName(technique.get("realm_id", "")), 0))


func start_substage_breakthrough(world_state: WorldState, character_runtime_id: int, material_item_runtime_id: int) -> Dictionary:
	var character: Variant = _available_character(world_state, character_runtime_id)
	if character == null or character.cultivation_state.substage_index >= 3:
		return _rejected("substage_target_invalid")
	var required_progress: int = _substage_progress_required(character, character.cultivation_state.substage_index)
	var qi_cost: int = 20 * int(character.cultivation_state.substage_index)
	# 2026-08-12 缺陷#3：小境突破灵石消耗（0→1:20 / 1→2:30 / 2→3:40），灵石消耗口。
	var stone_cost: int = SUBSTAGE_STONE_COST[int(character.cultivation_state.substage_index)]
	var material: Variant = world_state.items.get_item(material_item_runtime_id)
	if character.cultivation_state.progress_to_next_realm < required_progress or character.cultivation_state.immortal_qi_units < qi_cost:
		return _rejected("substage_resources_insufficient")
	if not _owns_spirit_stones(world_state, character, stone_cost):
		return _rejected("substage_spirit_stones_insufficient")
	if character.vital_state.health < 60 or not _controlled_material(character, material, MATERIAL_REALM_MAP.pill_for_realm(character.realm_definition_id)):
		return _rejected("substage_health_place_or_material_invalid")
	var job: Variant = _start_job(world_state, character, &"substage_breakthrough", 20 * DAY_TICKS)
	job.target_item_runtime_id = material.runtime_id
	job.target_substage_index = character.cultivation_state.substage_index + 1
	job.reserved_immortal_qi_units = qi_cost
	job.reserved_spirit_stone_cost = stone_cost
	material.reserved_job_runtime_id = job.runtime_id
	return {"accepted": true, "job_runtime_id": job.runtime_id, "errors": [] as Array[String]}


func start_realm_breakthrough(world_state: WorldState, character_runtime_id: int, material_item_runtime_id: int) -> Dictionary:
	var character: Variant = _available_character(world_state, character_runtime_id)
	if character == null or character.cultivation_state.substage_index != 3 or character.cultivation_state.progress_to_next_realm < 8000:
		return _rejected("realm_progress_or_substage_invalid")
	var current_rank: int = int(_realm_rank.get(character.realm_definition_id, 0))
	var next_realm: StringName = _realm_by_rank.get(current_rank + 1, &"")
	if next_realm.is_empty() or current_rank + 1 > int(_path_max_rank.get(character.path_definition_id, 0)):
		return _rejected("realm_content_or_path_limit_reached")
	var qi_cost: int = current_rank * 100
	var material: Variant = world_state.items.get_item(material_item_runtime_id)
	if character.cultivation_state.immortal_qi_units < qi_cost or character.vital_state.health < 80:
		return _rejected("realm_resources_health_or_place_invalid")
	var mastered_current_stage_techniques: Array[StringName] = _stage_books.progress(character)["mastered_technique_ids"]
	if not _controlled_material(character, material, MATERIAL_REALM_MAP.core_for_next_realm(next_realm)) or mastered_current_stage_techniques.size() < 4:
		return _rejected("realm_material_or_technique_invalid")
	var job: Variant = _start_job(world_state, character, &"realm_breakthrough", 45 * DAY_TICKS)
	job.target_item_runtime_id = material.runtime_id
	job.target_realm_definition_id = next_realm
	job.target_substage_index = 1
	job.reserved_immortal_qi_units = qi_cost
	var used_technique_ids: Array[String] = []
	for index: int in range(4):
		used_technique_ids.append(String(mastered_current_stage_techniques[index]))
	job.resolution_audit = {"used_technique_ids": used_technique_ids}
	material.reserved_job_runtime_id = job.runtime_id
	return {"accepted": true, "job_runtime_id": job.runtime_id, "errors": [] as Array[String]}


func complete_growth_job(world_state: WorldState, character: Variant, job: Variant) -> Dictionary:
	if job.job_type == &"study_technique":
		return _complete_study(world_state, character, job)
	if job.job_type == &"write_technique":
		return _complete_writing(world_state, character, job)
	if job.job_type in [&"substage_breakthrough", &"realm_breakthrough"]:
		return _complete_breakthrough(world_state, character, job)
	if job.job_type == &"use_lifespan_pill":
		return _complete_use_lifespan_pill(world_state, character, job)
	return {"succeeded": false, "result_code": &"unsupported_growth_job", "event_specs": [] as Array[Dictionary]}


func _complete_study(world_state: WorldState, character: Variant, job: Variant) -> Dictionary:
	var item: Variant = world_state.items.get_item(job.target_item_runtime_id)
	# 无论成功/失败，先解除本 Job 对物品的预留（避免夺物/死亡后预留残留导致读档校验失败）
	if item != null and int(item.reserved_job_runtime_id) == job.runtime_id:
		item.reserved_job_runtime_id = 0
	if item == null or not _item_accessible(world_state, character, item):
		return _result(false, &"study_book_lost", character.runtime_id, job.runtime_id)
	var chapter_id: StringName = job.target_chapter_ids[0]
	var roll := int(world_state.draw_random_u32(&"technique_learning") % 100)
	if roll >= 90:
		job.resolution_audit = {"chapter_id": String(chapter_id), "roll": roll, "success_percent": 90}
		return _result(false, &"technique_learning_failed", character.runtime_id, job.runtime_id)
	character.cultivation_state.mastered_chapter_ids.append(chapter_id)
	# StringName 默认排序比的是驻留指针地址，会随进程历史漂移；必须按字典序。
	DETERMINISTIC_SORT.string_names_in_place(character.cultivation_state.mastered_chapter_ids)
	character.cultivation_state.state_version += 1
	# 批次7：掌握功法章节 → 若该功法有绑定战斗技能则解锁并重装备
	if _combat_state != null:
		_combat_state.on_technique_chapter_mastered(character, chapter_id)
	if character.knowledge_state != null:
		character.knowledge_state.gain_knowledge(&"technique", chapter_id, character.knowledge_state.LEVEL_KNOWN, &"study_mastery", world_state.absolute_sim_tick)
	job.resolution_audit = {"chapter_id": String(chapter_id), "roll": roll, "success_percent": 90}
	return _result(true, &"technique_chapter_mastered", character.runtime_id, job.runtime_id, {"chapter_id": String(chapter_id)})


func _complete_writing(world_state: WorldState, character: Variant, job: Variant) -> Dictionary:
	for chapter_id: StringName in job.target_chapter_ids:
		if not character.cultivation_state.mastered_chapter_ids.has(chapter_id):
			return _result(false, &"writer_lost_chapter_mastery", character.runtime_id, job.runtime_id)
	var item := ITEM_SCRIPT.new()
	item.runtime_id = world_state.allocate_runtime_id()
	item.definition_id = &"item_copied_technique_manual"
	item.owner_character_runtime_id = character.runtime_id
	item.claimant_kind = &"character"
	item.claimant_runtime_id = character.runtime_id
	item.content_chapter_ids.assign(job.target_chapter_ids)
	item.created_sim_tick = world_state.absolute_sim_tick
	item.source_event_id = job.runtime_id
	if not world_state.items.add(item):
		return _result(false, &"written_book_creation_failed", character.runtime_id, job.runtime_id)
	# 熟知：写出功法书 → 对书中卷章获得"熟知"档知识
	if character.knowledge_state != null:
		for chapter_id: StringName in job.target_chapter_ids:
			character.knowledge_state.gain_knowledge(
				&"technique", chapter_id, character.knowledge_state.LEVEL_FAMILIAR, &"writing", world_state.absolute_sim_tick
			)
	return _result(true, &"technique_manual_written", character.runtime_id, job.runtime_id, {"created_item_runtime_id": item.runtime_id})


func _complete_breakthrough(world_state: WorldState, character: Variant, job: Variant) -> Dictionary:
	var item: Variant = world_state.items.get_item(job.target_item_runtime_id)
	if item == null or item.reserved_job_runtime_id != job.runtime_id or character.cultivation_state.immortal_qi_units < job.reserved_immortal_qi_units:
		return _result(false, &"breakthrough_reservation_lost", character.runtime_id, job.runtime_id)
	character.cultivation_state.immortal_qi_units -= job.reserved_immortal_qi_units
	# 2026-08-12 缺陷#3：小境突破灵石消耗结算（job 预留量扣减；reserved_spirit_stone_cost 默认 0 不影响大境突破）。
	var stone_cost: int = int(job.reserved_spirit_stone_cost)
	if stone_cost > 0 and not _consume_spirit_stones(world_state, character, stone_cost):
		return _result(false, &"spirit_stones_lost_before_settlement", character.runtime_id, job.runtime_id)
	_consume_reserved_item(world_state, item)
	character.cultivation_state.breakthrough_attempt_count += 1
	# 通晓：大阶段突破消耗突破核心 → 对该物品获得"通晓"档知识
	if job.job_type == &"realm_breakthrough" and character.knowledge_state != null and item != null:
		character.knowledge_state.gain_knowledge(
			&"item", item.definition_id, character.knowledge_state.LEVEL_MASTERED, &"breakthrough", world_state.absolute_sim_tick
		)
	var rank: int = int(_realm_rank.get(character.realm_definition_id, 1))
	var success_percent: int = 75 if job.job_type == &"substage_breakthrough" else maxi(45, 95 - rank * 15)
	var roll := int(world_state.draw_random_u32(&"cultivation_breakthrough") % 100)
	var payload := {"roll": roll, "success_percent": success_percent}
	if job.job_type == &"realm_breakthrough":
		payload["used_technique_ids"] = job.resolution_audit.get("used_technique_ids", []).duplicate()
	if roll < success_percent:
		# 升境（含大境界/小阶段）自动授予本境目录知识：本境全部阶段书 + 全部突破物品，起始 KNOWN(2)。
		# 让单位"知道本境有什么资源/书"，从而能识别、窥探、规划抢夺目标（P3-A）。
		var new_realm: StringName = job.target_realm_definition_id if job.job_type == &"realm_breakthrough" else character.realm_definition_id
		_grant_realm_catalog_knowledge(world_state, character, new_realm)
		if job.job_type == &"substage_breakthrough":
			character.cultivation_state.substage_index = job.target_substage_index
			character.cultivation_state.progress_to_next_realm = 0
			character.cultivation_state.last_breakthrough_result_code = &"substage_breakthrough_succeeded"
			_record_progression(character, world_state, &"substage_breakthrough_succeeded", payload)
			return _result(true, &"substage_breakthrough_succeeded", character.runtime_id, job.runtime_id, payload)
		character.realm_definition_id = job.target_realm_definition_id
		character.cultivation_state.substage_index = 1
		character.cultivation_state.progress_to_next_realm = 0
		var bonus: int = rank * 15 * 365 * DAY_TICKS
		character.cultivation_state.remaining_lifespan_sim_ticks += bonus
		character.cultivation_state.external_lifespan_extension_sim_ticks += bonus
		character.cultivation_state.last_breakthrough_result_code = &"realm_breakthrough_succeeded"
		payload["lifespan_bonus_sim_ticks"] = bonus
		# 批次7：突破大境界 → 刷新战斗属性（攻防血蓝速）+ 解锁新境界内置技能 + 槽位扩容 + 重装配
		if _combat_state != null:
			_combat_state.refresh_for_realm(character)
		_record_progression(character, world_state, &"realm_breakthrough_succeeded", payload)
		return _result(true, &"realm_breakthrough_succeeded", character.runtime_id, job.runtime_id, payload)
	character.cultivation_state.last_breakthrough_result_code = &"breakthrough_failed"
	character.vital_state.injury_severity = maxi(character.vital_state.injury_severity, 35 if job.job_type == &"substage_breakthrough" else 70)
	character.vital_state.health = maxi(1, 100 - character.vital_state.injury_severity)
	character.vital_state.state_version += 1
	# 突破失败扣修为（设计确认 30-60%，按境界递增：胎息30%/练气40%/筑基50%/紫府60%）
	var loss_ratio: float = 0.30 + rank * 0.10
	var lost_progress: int = int(character.cultivation_state.progress_to_next_realm * loss_ratio)
	character.cultivation_state.progress_to_next_realm = maxi(0, character.cultivation_state.progress_to_next_realm - lost_progress)
	payload["progress_lost"] = lost_progress
	payload["loss_ratio_percent"] = int(loss_ratio * 100)
	_record_progression(character, world_state, &"breakthrough_failed", payload)
	if job.job_type == &"realm_breakthrough" and rank >= 2 and roll >= 95:
		var death_result: Dictionary = _death.settle_death(world_state, character.runtime_id, &"realm_breakthrough_failed_fatal", job.runtime_id)
		return {"succeeded": false, "result_code": &"realm_breakthrough_failed_fatal", "event_specs": death_result.get("event_specs", [])}
	return _result(false, &"breakthrough_failed_injured", character.runtime_id, job.runtime_id, payload)


func start_use_lifespan_pill(world_state: WorldState, character_runtime_id: int, item_runtime_id: int) -> Dictionary:
	var character: Variant = _available_character(world_state, character_runtime_id)
	if character == null:
		return _rejected("character_unavailable")
	var item: Variant = world_state.items.get_item(item_runtime_id)
	if item == null or not LIFESPAN_PILL_CONFIG.is_lifespan_pill(item.definition_id) or not _controlled_material(character, item, item.definition_id):
		return _rejected("lifespan_pill_invalid_or_uncontrolled")
	var cult: Variant = character.cultivation_state
	# CD：距上次服用不足冷却期 → 拒绝（防单位时点连吃百颗加百年）。
	# last_pill=-1 表示从未服用，视为冷却已过的合法首服。
	var since_last_pill: int = world_state.absolute_sim_tick - cult.last_pill_consumed_sim_tick
	if cult.last_pill_consumed_sim_tick >= 0 and since_last_pill < LIFESPAN_PILL_CONFIG.LIFESPAN_PILL_COOLDOWN_SIM_TICKS:
		return _rejected("lifespan_pill_cooldown_active")
	# 加寿上限：已达"当前境界寿命均值 × 30%" → 再吃无效
	var cap: int = LIFESPAN_PILL_CONFIG.cap_sim_ticks(character.realm_definition_id)
	if cult.lifespan_pill_extension_sim_ticks >= cap:
		return _rejected("lifespan_pill_cap_reached")
	var job: Variant = _start_job(world_state, character, &"use_lifespan_pill", 3 * DAY_TICKS)
	job.target_item_runtime_id = item.runtime_id
	item.reserved_job_runtime_id = job.runtime_id
	return {"accepted": true, "job_runtime_id": job.runtime_id, "errors": [] as Array[String]}


func _complete_use_lifespan_pill(world_state: WorldState, character: Variant, job: Variant) -> Dictionary:
	var item: Variant = world_state.items.get_item(job.target_item_runtime_id)
	if item == null or item.reserved_job_runtime_id != job.runtime_id:
		return _result(false, &"lifespan_pill_lost", character.runtime_id, job.runtime_id)
	var cult: Variant = character.cultivation_state
	# 加寿前按"当前境界 cap"封顶：突破升境后 cap 跳变，已吃年数保留，仅限制本次与累计不超额。
	var cap: int = LIFESPAN_PILL_CONFIG.cap_sim_ticks(character.realm_definition_id)
	var remaining_cap: int = maxi(0, cap - cult.lifespan_pill_extension_sim_ticks)
	var years: float = LIFESPAN_PILL_CONFIG.years_for(item.definition_id)
	var add_ticks: int = mini(int(years * 365.0 * float(DAY_TICKS)), remaining_cap)
	cult.remaining_lifespan_sim_ticks += add_ticks
	cult.external_lifespan_extension_sim_ticks += add_ticks
	cult.lifespan_pill_extension_sim_ticks += add_ticks
	cult.last_pill_consumed_sim_tick = world_state.absolute_sim_tick
	cult.state_version += 1
	_consume_reserved_item(world_state, item)
	# 熟知：服下寿元丹 → 对该物品获"熟知"档知识（确认其真能加寿、值得追逐）
	if character.knowledge_state != null:
		character.knowledge_state.gain_knowledge(
			&"item", item.definition_id, character.knowledge_state.LEVEL_FAMILIAR, &"lifespan_pill_use", world_state.absolute_sim_tick
		)
	var payload := {"added_lifespan_sim_ticks": add_ticks, "definition_id": String(item.definition_id), "cap_sim_ticks": cap}
	return _result(true, &"lifespan_pill_consumed", character.runtime_id, job.runtime_id, payload)


func _start_job(world_state: WorldState, character: Variant, job_type: StringName, workload: int) -> Variant:
	var job := JOB_SCRIPT.new()
	job.runtime_id = world_state.allocate_runtime_id()
	job.job_type = job_type
	job.status = &"running"
	job.workload = workload
	job.created_sim_tick = world_state.absolute_sim_tick
	job.started_sim_tick = world_state.absolute_sim_tick
	job.last_update_sim_tick = world_state.absolute_sim_tick
	job.expected_completion_sim_tick = world_state.absolute_sim_tick + workload
	job.interrupt_policy = &"locked"
	job.origin_location_runtime_id = character.location_runtime_id
	character.decision_state.jobs.append(job)
	character.decision_state.foreground_job_runtime_id = job.runtime_id
	character.decision_state.decision_state_version += 1
	return job


func _available_character(world_state: WorldState, runtime_id: int) -> Variant:
	var character: Variant = world_state.characters.get_character(runtime_id)
	return character if character != null and character.life_state == &"alive" and character.decision_state.foreground_job_runtime_id <= 0 else null


func _item_accessible(world_state: WorldState, character: Variant, item: Variant) -> bool:
	if item.owner_character_runtime_id == character.runtime_id or item.location_runtime_id == character.location_runtime_id:
		return true
	if item.container_item_runtime_id > 0:
		var container: Variant = world_state.items.get_item(item.container_item_runtime_id)
		return container != null and (container.owner_character_runtime_id == character.runtime_id or container.location_runtime_id == character.location_runtime_id)
	return false


# P3-A：升境自动授予「新境界」目录知识。
# 口径与初始出生授予完全一致，统一走 RealmCatalogKnowledgeService（见该文件顶部三表口径说明）。
# 起始 LEVEL_KNOWN(2)：单位知道"有此书/此物"但不知细节；靠后续 study/rumor 升 FAMILIAR(3)
# 才能精确认物→精准抢夺，留足成长空间。
func _grant_realm_catalog_knowledge(world_state: WorldState, character: Variant, realm_id: StringName) -> void:
	if _realm_catalog_knowledge == null:
		return
	_realm_catalog_knowledge.grant_for_realm(world_state, character, realm_id, &"realm_awakening")


func _technique_compatible(character: Variant, technique: Dictionary) -> bool:
	var compatible_paths: Array[String] = []
	var raw_paths: Variant = technique.get("compatible_path_ids", "")
	if raw_paths is String:
		compatible_paths.assign(String(raw_paths).split("|", false))
	elif raw_paths is Array:
		for raw_path: Variant in raw_paths:
			compatible_paths.append(String(raw_path))
	return compatible_paths.has(String(character.path_definition_id)) and int(_realm_rank.get(StringName(technique["realm_id"]), 99)) <= int(_realm_rank.get(character.realm_definition_id, 0))


func _controlled_material(character: Variant, item: Variant, definition_id: StringName) -> bool:
	return item != null and item.definition_id == definition_id and item.owner_character_runtime_id == character.runtime_id and item.claimant_kind == &"character" and item.claimant_runtime_id == character.runtime_id and item.reserved_job_runtime_id <= 0 and item.reserved_trade_runtime_id <= 0


func _substage_progress_required(character: Variant, substage_index: int) -> int:
	# 小阶段修为需求：按境界×小阶段递增（设计确认：胎息1500/2500/3500、练气3000/5000/7000、筑基4000/7000/10000）
	# 注意：realms.csv 的 rank 为 1-based（胎息=1，练气=2，筑基=3，紫府=4），
	# _realm_rank 查表返回的是 1-based，此表必须与之对齐。
	var rank: int = int(_realm_rank.get(character.realm_definition_id, 1))
	var table := {
		1: [1500, 2500, 3500],   # 胎息
		2: [3000, 5000, 7000],   # 练气
		3: [4000, 7000, 10000],  # 筑基
		4: [12000, 20000, 28000], # 紫府
	}
	var row: Array = table.get(rank, table[1])
	var idx: int = clampi(substage_index - 1, 0, row.size() - 1)
	return int(row[idx])


func _consume_reserved_item(world_state: WorldState, item: Variant) -> void:
	item.reserved_job_runtime_id = 0
	if item.quantity > 1:
		item.quantity -= 1
	else:
		world_state.items.remove(item.runtime_id)


# 2026-08-12 缺陷#3：灵石持有判定（角色持有、未预留的灵石堆，quantity 足够）。
func _owns_spirit_stones(world_state: WorldState, character: Variant, cost: int) -> bool:
	if cost <= 0:
		return true
	for item: Variant in world_state.items.get_items_owned_by(character.runtime_id):
		if item.definition_id == &"item_spirit_stone" and item.quantity >= cost and item.reserved_job_runtime_id <= 0 and item.reserved_trade_runtime_id <= 0:
			return true
	return false


# 2026-08-12 缺陷#3：灵石消耗（从持有堆中扣减指定数量，堆空则移除）。
func _consume_spirit_stones(world_state: WorldState, character: Variant, cost: int) -> bool:
	if cost <= 0:
		return true
	for item: Variant in world_state.items.get_items_owned_by(character.runtime_id):
		if item.definition_id == &"item_spirit_stone" and item.quantity >= cost and item.reserved_job_runtime_id <= 0 and item.reserved_trade_runtime_id <= 0:
			item.quantity -= cost
			if item.quantity <= 0:
				world_state.items.remove(item.runtime_id)
			return true
	return false


func _record_progression(character: Variant, world_state: WorldState, result_code: StringName, payload: Dictionary) -> void:
	character.cultivation_state.progression_history.append({"result_code": String(result_code), "sim_tick": world_state.absolute_sim_tick, "payload": payload.duplicate(true)})
	character.cultivation_state.state_version += 1


func _result(succeeded: bool, result_code: StringName, character_id: int, job_id: int, payload: Dictionary = {}) -> Dictionary:
	var event_payload := payload.duplicate(true)
	event_payload["character_runtime_id"] = character_id
	event_payload["job_runtime_id"] = job_id
	return {"succeeded": succeeded, "result_code": result_code, "event_specs": [{"actor_ids": [character_id], "event_type": &"cultivation_progression_resolved", "payload": event_payload, "priority": 35, "result_code": result_code, "target_ids": [character_id]}]}


func _rejected(reason: String) -> Dictionary:
	return {"accepted": false, "errors": [] as Array[String], "reason_code": reason, "job_runtime_id": 0}
