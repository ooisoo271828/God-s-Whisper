class_name PopulationRecruitmentService
extends RefCounted

const CHARACTER_SCRIPT := preload("res://src/sim/state/characters/character_state.gd")
const DECISION_SCRIPT := preload("res://src/sim/state/characters/character_decision_state.gd")
const GOAL_SCRIPT := preload("res://src/sim/state/characters/long_term_goal_state.gd")
const COGNITION_SEEDING := preload("res://src/sim/characters/cognition_seeding_service.gd")
const REALM_CATALOG_KNOWLEDGE_SCRIPT := preload("res://src/sim/characters/realm_catalog_knowledge_service.gd")
const STREAM: StringName = &"population_recruitment"
const MINUTES_PER_YEAR: int = 365 * 1440
const RECRUIT_REALM_LIFESPAN_YEARS: int = 55
const SURNAMES: Array[String] = ["顾", "江", "林", "陆", "宁", "沈", "苏", "唐", "温", "叶", "云", "赵"]
const GIVEN_NAMES: Array[String] = ["安澜", "承岳", "归鹤", "景明", "清和", "若川", "守一", "闻溪", "玄策", "知微", "昭宁", "子衿"]
const PATH_IDS: Array[StringName] = [&"path_chixiao_fire", &"path_hanyuan_water", &"path_liuyun_talisman", &"path_qingmu_vitality", &"path_taixu_sword", &"path_xuanyue_body"]
# DEC-002 批C：新人初始长期目标不再硬编码为"推进个人修行"。
# 旧实现使每一批补员都只带修炼目标，世代更替后探索类目标人口从 6 衰减到 1（月12→月120），
# 导致 _append_exploration_stimulus 不再发好奇刺激、5 个 move_explore 策略全 0 选中、认知面持续萎缩。
# 权重对齐 m1_default 场景的初始 40 人分布：修炼30% / 宗门20% / 探索15% / 后辈15% / 守成10% / 见闻10%。
const INITIAL_GOAL_WEIGHTS: Array[Dictionary] = [
	{"goal_type_id": &"goal_type_advance_cultivation", "life_axis_id": &"life_axis_self_ascension", "weight": 30},
	{"goal_type_id": &"goal_type_strengthen_organization", "life_axis_id": &"life_axis_strengthen_organization", "weight": 20},
	{"goal_type_id": &"goal_type_explore_world", "life_axis_id": &"life_axis_seek_freedom", "weight": 15},
	{"goal_type_id": &"goal_type_support_juniors", "life_axis_id": &"life_axis_support_juniors", "weight": 15},
	{"goal_type_id": &"goal_type_preserve_stable_life", "life_axis_id": &"life_axis_preserve_stability", "weight": 10},
	{"goal_type_id": &"goal_type_accumulate_knowledge", "life_axis_id": &"life_axis_pursue_knowledge", "weight": 10},
]
const INITIAL_GOAL_WEIGHT_TOTAL: int = 100

var _calendar: CalendarService
var _rule: Dictionary = {}
var _technique_by_chapter: Dictionary = {}
var _realm_catalog_knowledge: RefCounted  # RealmCatalogKnowledgeService（新人出生自带胎息知识库）
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog, calendar: CalendarService) -> void:
	_rule = {}
	_technique_by_chapter = {}
	_errors = []
	_calendar = calendar
	if catalog == null or _calendar == null or not _calendar.is_loaded:
		_errors.append("补员服务缺少配置或可用历法。")
		return
	_realm_catalog_knowledge = REALM_CATALOG_KNOWLEDGE_SCRIPT.new(catalog)
	_errors.append_array(_realm_catalog_knowledge.get_errors())
	var rows: Array[Dictionary] = catalog.get_csv_rows(&"recruitment_rules")
	if rows.size() != 1:
		_errors.append("MVP补员规则必须恰有一行。")
		return
	_rule = rows[0]
	if int(_rule["low_population_max"]) >= int(_rule["stable_population_max"]):
		_errors.append("补员人口分档边界非法。")
	for prefix: String in ["low", "stable", "high"]:
		if int(_rule["%s_min_newcomers" % prefix]) > int(_rule["%s_max_newcomers" % prefix]):
			_errors.append("补员%s档最小人数大于最大人数。" % prefix)
	if int(_rule["min_entry_age"]) > int(_rule["max_entry_age"]):
		_errors.append("补员年龄区间非法。")
	if not _rule.has("population_target") or int(_rule["population_target"]) <= 0:
		_errors.append("补员目标人口非法。")
	if not _rule.has("deficit_fill_permille") or int(_rule["deficit_fill_permille"]) <= 0 or int(_rule["deficit_fill_permille"]) > 1000:
		_errors.append("补员缺口补齐千分数非法（须 1–1000）。")
	if not _rule.has("max_newcomers_per_batch") or int(_rule["max_newcomers_per_batch"]) <= 0:
		_errors.append("补员单批上限非法。")
	if not _rule.has("emergency_population_floor") or int(_rule["emergency_population_floor"]) <= 0:
		_errors.append("补员濒危人口下限非法。")
	if not _rule.has("emergency_min_newcomers") or int(_rule["emergency_min_newcomers"]) < 0:
		_errors.append("补员濒危保底人数非法。")
	var technique_by_id: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"technique_definitions"):
		technique_by_id[StringName(row["technique_id"])] = row
	for row: Dictionary in catalog.get_csv_rows(&"technique_chapters"):
		_technique_by_chapter[StringName(row["chapter_id"])] = technique_by_id.get(StringName(row["technique_id"]), {})


func get_errors() -> Array[String]:
	return _errors.duplicate()


func settle_due_batches(world_state: WorldState) -> Dictionary:
	var event_specs: Array[Dictionary] = []
	if not _errors.is_empty():
		return {"errors": _errors.duplicate(), "event_specs": event_specs, "created_character_runtime_ids": [] as Array[int]}
	var date: LunarDateSnapshot = _calendar.date_from_sim_tick(world_state.absolute_sim_tick)
	if date == null:
		return {"errors": ["补员批次无法解析当前历法时刻。"], "event_specs": event_specs, "created_character_runtime_ids": [] as Array[int]}
	var absolute_year: int = (date.jiazi_cycle - 1) * 60 + date.year_index
	var interval: int = int(_rule["interval_years"])
	if date.month_sequence != 1 or date.lunar_day != 1 or absolute_year <= 0:
		return {"errors": [] as Array[String], "event_specs": event_specs, "created_character_runtime_ids": [] as Array[int]}
	var next_batch_year: int = world_state.last_recruitment_batch_absolute_year + interval
	if next_batch_year > absolute_year:
		return {"errors": [] as Array[String], "event_specs": event_specs, "created_character_runtime_ids": [] as Array[int]}
	var created_ids: Array[int] = []
	while next_batch_year <= absolute_year:
		var batch_result: Dictionary = _settle_batch(world_state, next_batch_year)
		event_specs.append_array(batch_result["event_specs"])
		created_ids.append_array(batch_result["created_character_runtime_ids"])
		world_state.last_recruitment_batch_absolute_year = next_batch_year
		world_state.recruitment_batch_count += 1
		next_batch_year += interval
	return {"errors": [] as Array[String], "event_specs": event_specs, "created_character_runtime_ids": created_ids}


func _settle_batch(world_state: WorldState, batch_year: int) -> Dictionary:
	var alive_before: int = _alive_population(world_state)
	var band: String = _population_band(alive_before)
	# 动态补齐：按"目标人口 − 当前在世人口"的缺口，补齐其千分数；濒危时保底。
	var target: int = int(_rule["population_target"])
	var deficit: int = maxi(0, target - alive_before)
	var permille: int = int(_rule["deficit_fill_permille"])
	var newcomer_count: int = int((deficit * permille + 999) / 1000)  # 向上取整
	if alive_before < int(_rule["emergency_population_floor"]):
		newcomer_count = maxi(newcomer_count, int(_rule["emergency_min_newcomers"]))
	newcomer_count = mini(newcomer_count, int(_rule["max_newcomers_per_batch"]))
	newcomer_count = maxi(0, newcomer_count)
	var event_specs: Array[Dictionary] = []
	var created_ids: Array[int] = []
	# 2026-08-12 重构（1.7 + 1.2）：新投胎人口全部以散修身份进入世界（organization_runtime_id=0）；
	# 入宗走自愿申请/被招募路径（1.8），系统不再按分数把新人硬分配给宗门。
	for sequence: int in range(newcomer_count):
		var path_id: StringName = _random_path(world_state)
		var location: Variant = _entry_location(world_state)
		var character: Variant = _create_character(world_state, batch_year, sequence, path_id, location)
		created_ids.append(character.runtime_id)
		event_specs.append(_event(&"newcomer_entered_world", &"newcomer_generated", character, {
			"absolute_year": batch_year, "age_years": batch_year - character.birth_year, "path_definition_id": String(path_id),
		}))
	event_specs.append({
		"actor_ids": created_ids.duplicate(), "event_type": &"recruitment_batch_completed",
		"payload": {"absolute_year": batch_year, "alive_population_before": alive_before, "created_character_runtime_ids": created_ids.duplicate(), "population_band": band},
		"priority": 31, "result_code": &"five_year_recruitment_settled", "target_ids": created_ids.duplicate(),
	})
	return {"event_specs": event_specs, "created_character_runtime_ids": created_ids}


# 2026-08-12 重构（1.7 + 1.2）：废除"按分数把新人分配给宗门"整套逻辑——
#   _build_organization_reviews / _select_organization_opportunity / _apply_organization_admission /
#   _manual_opportunities / _alive_organization_members 全部删除。
# 新人进入世界全为散修（organization_runtime_id=0），入宗走 1.8 自愿申请/被招募路径。


func _create_character(world_state: WorldState, batch_year: int, sequence: int, path_id: StringName, location: Variant) -> Variant:
	var character := CHARACTER_SCRIPT.new()
	character.runtime_id = world_state.allocate_runtime_id()
	character.definition_id = StringName("character_recruit_%d_%d_%d" % [batch_year, sequence + 1, character.runtime_id])
	character.display_name = SURNAMES[world_state.random_streams.next_int_range(STREAM, 0, SURNAMES.size())] + GIVEN_NAMES[world_state.random_streams.next_int_range(STREAM, 0, GIVEN_NAMES.size())]
	var age: int = world_state.random_streams.next_int_range(STREAM, int(_rule["min_entry_age"]), int(_rule["max_entry_age"]) + 1)
	character.birth_year = batch_year - age
	character.birth_month = 1; character.birth_day = 1
	character.path_definition_id = path_id; character.realm_definition_id = &"realm_fetal_breath"
	character.location_runtime_id = location.runtime_id; character.cell_runtime_id = location.cell_runtime_id
	# 新投胎人口一律散修（无宗门）。
	character.organization_runtime_id = 0
	character.cultivation_state.remaining_lifespan_sim_ticks = maxi(5, RECRUIT_REALM_LIFESPAN_YEARS - age) * MINUTES_PER_YEAR
	character.cultivation_state.last_lifespan_settled_sim_tick = world_state.absolute_sim_tick
	character.livelihood_state.basic_resource_units = 3
	character.cultivation_state.immortal_rice_units = 3
	character.decision_state = DECISION_SCRIPT.new()
	var personality: Dictionary = {}
	for key: String in ["risk_taking", "ambition", "time_preference", "promise_keeping", "harm_attitude", "suspicion", "sociability"]:
		personality[key] = world_state.random_streams.next_int_range(STREAM, 20, 81)
	character.decision_state.personality.innate_base.set_from_dict(personality)
	var initial_profile: Dictionary = _roll_initial_goal_profile(world_state)
	character.decision_state.life_axis_definition_id = StringName(initial_profile["life_axis_id"])
	character.decision_state.life_axis_started_sim_tick = world_state.absolute_sim_tick
	character.decision_state.next_life_review_year_index = batch_year + 5
	character.decision_state.next_life_review_month_sequence = 1
	var goal := GOAL_SCRIPT.new(); goal.runtime_id = world_state.allocate_runtime_id(); goal.goal_type_definition_id = StringName(initial_profile["goal_type_id"])
	goal.source_kind = &"life_axis"; goal.axis_relationship = &"supports"; goal.status = &"primary_active"; goal.target_definition_id = path_id; goal.created_sim_tick = world_state.absolute_sim_tick
	character.decision_state.long_term_goals.append(goal); character.decision_state.primary_active_goal_runtime_id = goal.runtime_id
	_seed_entry_cognition(world_state, character, location)
	# P3-A：新人入世即自带胎息知识库（与建局初始人口同口径）。
	# 胎息是修行者的起点境界，本作不设「凡人→胎息」突破；漏掉这里会让世代更替后
	# 新生人口全员无目录知识，窥探/认物/抢夺链随人口换血而衰减。
	if _realm_catalog_knowledge != null:
		_realm_catalog_knowledge.grant_for_realm(world_state, character, character.realm_definition_id, &"realm_catalog_innate")
	world_state.characters.add(character); location.character_runtime_ids.append(character.runtime_id); location.character_runtime_ids.sort()
	return character


## DEC-002 批C：按权重抽取新人的初始长期目标 + 配套生命轴（六类目标与六条生命轴一一对应）。
## 所有新人均为散修（无宗门），抽到"壮大宗门"时回退为"推进个人修行"，避免生成无所指的目标。
## 后续若想入宗，走 1.8 自愿申请/被招募路径（由行为与信息动力学驱动，非出生硬指派）。
func _roll_initial_goal_profile(world_state: WorldState) -> Dictionary:
	var pick: int = world_state.random_streams.next_int_range(STREAM, 0, INITIAL_GOAL_WEIGHT_TOTAL)
	var chosen: Dictionary = INITIAL_GOAL_WEIGHTS[0]
	for entry: Dictionary in INITIAL_GOAL_WEIGHTS:
		pick -= int(entry["weight"])
		if pick < 0:
			chosen = entry
			break
	if StringName(chosen["goal_type_id"]) == &"goal_type_strengthen_organization":
		return INITIAL_GOAL_WEIGHTS[0]
	return chosen


## DEC-002 批C/批D′-1：新人入世认知起点由"仅自身地点"补齐到共享播种口径（默认 2 跳邻域）。
## 旧实现只登记自身地点，新人开局对整张图一无所知，合法性闸 _has_hunt_target 直接判掉所有 move_resource 候选。
## 与 job_scheduler._learn_arrival_surroundings、world_bootstrap_service 走同一条 CognitionSeedingService。
func _seed_entry_cognition(world_state: WorldState, character: Variant, location: Variant) -> void:
	COGNITION_SEEDING.seed_surroundings(world_state, character, location)


func _entry_location(world_state: WorldState) -> Variant:
	# 散修入世落点：优先无主 travel_anchor（中立聚集点），其余回退首地点。
	for data: Dictionary in world_state.map_state.to_canonical_dict()["locations"]:
		var cell: Variant = world_state.map_state.get_cell(int(data["cell_runtime_id"]))
		if StringName(data["location_type"]) == &"travel_anchor" and cell != null and cell.owner_organization_runtime_id == 0:
			return world_state.map_state.get_location(int(data["runtime_id"]))
	return world_state.map_state.get_location(int(world_state.map_state.to_canonical_dict()["locations"][0]["runtime_id"]))


func _random_path(world_state: WorldState) -> StringName:
	return PATH_IDS[world_state.random_streams.next_int_range(STREAM, 0, PATH_IDS.size())]


func _alive_population(world_state: WorldState) -> int:
	var result := 0
	for runtime_id: int in world_state.characters.get_runtime_ids():
		if world_state.characters.get_character(runtime_id).life_state == &"alive": result += 1
	return result


func _population_band(alive_population: int) -> String:
	if alive_population <= int(_rule["low_population_max"]): return "low"
	if alive_population <= int(_rule["stable_population_max"]): return "stable"
	return "high"


func _event(event_type: StringName, result_code: StringName, character: Variant, payload: Dictionary) -> Dictionary:
	var event_payload := payload.duplicate(true); event_payload["character_runtime_id"] = character.runtime_id
	return {"actor_ids": [character.runtime_id], "event_type": event_type, "payload": event_payload, "priority": 32, "result_code": result_code, "target_ids": [character.runtime_id]}
