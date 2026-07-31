extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const JOB_SCHEDULER_SCRIPT := preload("res://src/sim/systems/phases/job_scheduler.gd")
const ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")
const PLAN_STEP_SCRIPT := preload("res://src/sim/state/characters/character_plan_step_state.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		return ["M2.6野外挑战测试配置加载失败：%s" % " | ".join(config_result.errors)]
	var catalog: ConfigCatalog = config_result.catalog
	_test_victory_creates_owned_item(failures, catalog)
	_test_low_risk_retreat_consumes_no_random_draw(failures, catalog)
	_test_failure_causes_injury(failures, catalog)
	_test_fatal_failure_drops_owned_items(failures, catalog)
	return failures


func _test_victory_creates_owned_item(failures: Array[String], catalog: ConfigCatalog) -> void:
	var context: Dictionary = _new_challenge_context(catalog, 2601, 100, &"realm_zifu", 20)
	var result: Dictionary = _run_challenge(context)
	_expect_equal(failures, result["job"].result_code, &"challenge_victory", "高能力人物应稳定完成焚风台挑战。")
	var owned: Array = context["world"].items.get_items_owned_by(context["character"].runtime_id)
	var ember_found := false
	for item: Variant in owned:
		if item.definition_id == &"item_burning_ember":
			ember_found = true
			_expect_equal(failures, item.source_challenge_definition_id, &"challenge_burning_wind", "奖励应保留来源挑战。")
	_expect_true(failures, ember_found, "挑战胜利应生成一件挑战奖励物品。")
	_expect_true(failures, context["world"].items.validate(context["world"]).is_empty(), "胜利后的物品所有权引用必须闭合。")
	var query := _new_query(context)
	var detail: RefCounted = query.get_character_detail(context["character"].runtime_id)
	var ember_in_snapshot := false
	for snapshot_item: Dictionary in detail.owned_items:
		if StringName(snapshot_item["definition_id"]) == &"item_burning_ember":
			ember_in_snapshot = true
	_expect_true(failures, ember_in_snapshot, "人物详情快照应显示挑战奖励。")
	_expect_equal(failures, StringName(detail.last_wilderness_challenge["result_code"]), &"challenge_victory", "人物详情快照应显示最近挑战结局。")
	_expect_audit_and_event(failures, result, &"challenge_victory")


func _test_low_risk_retreat_consumes_no_random_draw(failures: Array[String], catalog: ConfigCatalog) -> void:
	var context: Dictionary = _new_challenge_context(catalog, 2602, 0, &"realm_fetal_breath", 0)
	var result: Dictionary = _run_challenge(context)
	var audit: Dictionary = result["job"].resolution_audit
	_expect_equal(failures, result["job"].result_code, &"challenge_retreated", "能力不足且低冒险倾向时应主动撤退。")
	_expect_equal(failures, audit["raw_roll"], -1, "主动撤退不应伪造随机结果。")
	_expect_equal(failures, audit["draw_count_after"], audit["draw_count_before"], "主动撤退不应消耗挑战随机流。")
	_expect_audit_and_event(failures, result, &"challenge_retreated")


func _test_failure_causes_injury(failures: Array[String], catalog: ConfigCatalog) -> void:
	var seed: int = _find_seed_for_first_roll(8, 80)
	var context: Dictionary = _new_challenge_context(catalog, seed, 100, &"realm_fetal_breath", 0)
	var result: Dictionary = _run_challenge(context)
	var character: Variant = context["character"]
	_expect_equal(failures, result["job"].result_code, &"challenge_failed_injured", "未取胜且避开致死区间时应受伤。")
	_expect_equal(failures, character.life_state, &"alive", "受伤结局不应误标记死亡。")
	_expect_equal(failures, character.vital_state.injury_severity, 65, "伤势严重度应来自挑战CSV。")
	_expect_equal(failures, character.vital_state.health, 35, "伤害应落入权威生命状态。")
	_expect_equal(failures, result["job"].resolution_audit["input_health"], 100, "审计必须记录结算前生命值。")
	_expect_audit_and_event(failures, result, &"challenge_failed_injured")
	var calendar := CalendarService.new()
	var calendar_errors: Array[String] = calendar.load_default_tables()
	_expect_true(failures, calendar_errors.is_empty(), "受伤恢复闭环应能加载历法。")
	var orchestrator := ORCHESTRATOR_SCRIPT.new(context["world"], calendar, catalog)
	var safety := 0
	while character.vital_state.injury_severity > 0 and safety < 5:
		safety += 1
		_run_month(failures, orchestrator, "挑战受伤恢复月%d" % safety)
	_expect_equal(failures, character.vital_state.injury_severity, 0, "挑战受伤后应由既有恢复规划在有限月份内治愈。")
	_expect_equal(failures, character.vital_state.health, 100, "恢复 Job 完成后应恢复健康。")


func _test_fatal_failure_drops_owned_items(failures: Array[String], catalog: ConfigCatalog) -> void:
	var seed: int = _find_seed_for_first_roll(0, 8)
	var context: Dictionary = _new_challenge_context(catalog, seed, 100, &"realm_fetal_breath", 0)
	var world: WorldState = context["world"]
	var character: Variant = context["character"]
	var carried := ITEM_SCRIPT.new()
	carried.runtime_id = world.allocate_runtime_id()
	carried.definition_id = &"item_xuansha_fragment"
	carried.owner_character_runtime_id = character.runtime_id
	carried.created_sim_tick = world.absolute_sim_tick
	world.items.add(carried)
	var result: Dictionary = _run_challenge(context)
	_expect_equal(failures, result["job"].result_code, &"challenge_failed_dead", "致死随机区间应产生死亡结局。")
	_expect_equal(failures, character.life_state, &"dead", "死亡结局必须写入权威生命状态。")
	_expect_equal(failures, character.vital_state.health, 0, "死亡人物生命值应归零。")
	_expect_equal(failures, world.items.get_items_owned_by(character.runtime_id).size(), 0, "死亡人物不应继续持有物品。")
	_expect_equal(failures, carried.location_runtime_id, character.location_runtime_id, "死亡掉落应留在事发地点。")
	_expect_true(failures, result["job"].resolution_audit["dropped_item_runtime_ids"].has(carried.runtime_id), "结算审计应列出掉落物品。")
	_expect_true(failures, world.items.validate(world).is_empty(), "死亡掉落后的物品地点引用必须闭合。")
	var query := _new_query(context)
	var location_detail: RefCounted = query.get_location_detail(character.location_runtime_id)
	var carried_dropped := false
	for dropped: Dictionary in location_detail.dropped_items:
		if StringName(dropped["definition_id"]) == &"item_xuansha_fragment":
			carried_dropped = true
	_expect_true(failures, carried_dropped, "地点详情快照应显示死亡掉落物品。")
	_expect_audit_and_event(failures, result, &"challenge_failed_dead")


func _new_challenge_context(catalog: ConfigCatalog, seed: int, risk_taking: int, realm_id: StringName, resources: int) -> Dictionary:
	var world := WorldState.new()
	world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	var bootstrap_errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not bootstrap_errors.is_empty():
		return {"error": " | ".join(bootstrap_errors)}
	var character: Variant = world.characters.get_character_by_definition_id(&"character_jiang_hanting")
	var location: Variant = world.map_state.get_location_by_definition_id(&"location_burning_wind_platform")
	world.move_character(character.runtime_id, location.runtime_id)
	character.realm_definition_id = realm_id
	character.vital_state.health = 100
	character.vital_state.injury_severity = 0
	character.livelihood_state.basic_resource_units = resources
	character.decision_state.personality.innate_base.set_from_dict({"risk_taking": risk_taking})
	_install_challenge_step(world, character)
	return {"catalog": catalog, "character": character, "world": world}


func _install_challenge_step(world: WorldState, character: Variant) -> void:
	var decision: Variant = character.decision_state
	for previous_step: Variant in decision.rolling_plan_steps:
		if previous_step.status in [&"planned", &"ready", &"in_progress", &"blocked"]:
			previous_step.status = &"cancelled"
	var strategy_runtime_id: int = world.allocate_runtime_id()
	decision.current_strategy_runtime_id = strategy_runtime_id
	decision.current_strategy_definition_id = &"strategy_attempt_wilderness_challenge"
	var step := PLAN_STEP_SCRIPT.new()
	step.runtime_id = world.allocate_runtime_id()
	step.strategy_runtime_id = strategy_runtime_id
	step.step_kind = &"attempt_challenge"
	step.desired_outcome_code = &"challenge_resolved"
	step.status = &"ready"
	step.created_sim_tick = world.absolute_sim_tick
	decision.rolling_plan_steps.append(step)
	decision.rolling_plan_step_runtime_ids.append(step.runtime_id)


func _run_challenge(context: Dictionary) -> Dictionary:
	if context.has("error"):
		return {"error": context["error"], "events": [], "job": null}
	var world: WorldState = context["world"]
	var character: Variant = context["character"]
	var scheduler := JOB_SCHEDULER_SCRIPT.new(context["catalog"])
	scheduler.execute(world)
	var job: Variant = _foreground_job(character)
	world.apply_time_advance(job.workload)
	scheduler.execute(world)
	return {"events": scheduler.drain_domain_event_specs(), "job": job}


func _foreground_job(character: Variant) -> Variant:
	for job: Variant in character.decision_state.jobs:
		if job.runtime_id == character.decision_state.foreground_job_runtime_id:
			return job
	return null


func _find_seed_for_first_roll(minimum: int, maximum_exclusive: int) -> int:
	for seed: int in range(1, 10000):
		var streams := RandomStreamService.new()
		streams.initialize(seed)
		var roll: int = int(streams.next_u32(&"wilderness_challenge") % 100)
		if roll >= minimum and roll < maximum_exclusive:
			return seed
	return -1


func _new_query(context: Dictionary) -> QueryService:
	var calendar := CalendarService.new()
	calendar.load_default_tables()
	return QueryService.new(context["world"], calendar, context["catalog"])


func _run_month(failures: Array[String], orchestrator: RefCounted, context: String) -> void:
	var start: CommandExecutionResult = orchestrator.start_month()
	if not start.is_accepted():
		failures.append("%s无法开始。" % context)
		return
	for phase_index: int in range(6):
		var result: CommandExecutionResult = orchestrator.run_next_phase()
		if not result.is_accepted():
			failures.append("%s第%d阶段失败。" % [context, phase_index])
			return


func _expect_audit_and_event(failures: Array[String], result: Dictionary, expected_result: StringName) -> void:
	var audit: Dictionary = result["job"].resolution_audit
	_expect_equal(failures, StringName(audit.get("result_code", "")), expected_result, "Job审计结果码应与权威结果一致。")
	var found := false
	for event_spec: Dictionary in result["events"]:
		if event_spec.get("event_type") == &"wilderness_challenge_resolved" and event_spec.get("result_code") == expected_result:
			found = true
	_expect_true(failures, found, "每次挑战结算都应产生独立领域事件。")


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
