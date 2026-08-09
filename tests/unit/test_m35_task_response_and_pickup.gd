extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")
const EXECUTION_SCRIPT := preload("res://src/sim/organizations/organization_task_execution_service.gd")
const JOB_SCRIPT := preload("res://src/sim/state/characters/character_job_state.gd")
const SAVE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")
const QUERY_SCRIPT := preload("res://src/sim/queries/query_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var context := _new_context(failures, 3501)
	if context.is_empty():
		return failures
	var world: WorldState = context["world"]
	var organization: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var orchestrator: RefCounted = context["orchestrator"]
	_advance_to_active_decision(orchestrator)
	orchestrator.run_next_phase()
	var task: Variant = organization.tasks[0]
	var slot: Variant = organization.task_participant_slots[0]
	var character: Variant = world.characters.get_character(slot.assigned_character_runtime_id)
	var source_item: Variant = world.items.get_item(task.target_item_runtime_id)
	# 回应时序随结算节奏变化：DEC-002 结算前置让任务链整体提前一拍，
	# 回应可能已在本月早期相位（character_planning）发生，不再绑定固定相位，
	# 扫描后续相位直到拿到回应事件。
	var response_result: Variant = null
	var phases_consumed := 0
	for phase_index: int in range(6):
		var phase_result: Variant = orchestrator.run_next_phase()
		phases_consumed += 1
		if _count_event_type(phase_result.events, &"organization_task_response_recorded") > 0:
			response_result = phase_result
			break
	if response_result == null:
		failures.append("任务发布后应出现人物回应相位。")
		return failures
	_expect_equal(failures, task.status, &"in_progress", "人物回应后任务应进入执行中。")
	_expect_equal(failures, character.decision_state.organization_task_commitments.size(), 1, "接受任务必须建立独立任务承诺。")
	var commitment: Variant = character.decision_state.organization_task_commitments[0]
	_expect_equal(failures, commitment.response, &"accepted", "首条默认链应明确记录接受回应。")
	_expect_equal(failures, commitment.execution_stance, &"best_effort", "回应与执行立场必须分别记录。")
	_expect_equal(failures, slot.status, &"claimed", "接受后参与席位应被领取。")
	_expect_equal(failures, source_item.location_runtime_id, task.source_location_runtime_id, "仅回应不得提前移动任务物品。")
	_expect_equal(failures, _count_event_type(response_result.events, &"organization_task_response_recorded"), 1, "接受回应应产生独立事件。")
	_expect_equal(failures, _count_event_type(response_result.events, &"organization_task_stance_selected"), 1, "执行立场应产生独立事件。")

	var invalid_pickup_job := JOB_SCRIPT.new()
	invalid_pickup_job.source_organization_task_runtime_id = task.runtime_id
	invalid_pickup_job.source_task_commitment_runtime_id = commitment.runtime_id
	invalid_pickup_job.job_type = &"organization_task_pickup"
	var invalid_pickup: Dictionary = EXECUTION_SCRIPT.new(context["catalog"]).complete_task_job(world, character, invalid_pickup_job)
	_expect_equal(failures, invalid_pickup.get("result_code"), &"pickup_time_space_invalid", "人物未到领取地点时必须拒绝领取。")

	_finish_current_month(orchestrator, 6 - phases_consumed)
	var month_guard := 0
	while commitment.stage != &"return_to_target" and month_guard < 36:
		_run_month(orchestrator)
		month_guard += 1
	_expect_equal(failures, commitment.stage, &"return_to_target", "人物应通过真实移动与领取 Job 进入返程阶段。")
	_expect_equal(failures, source_item.owner_character_runtime_id, character.runtime_id, "合法领取后物品应由执行人物持有。")
	_expect_equal(failures, source_item.location_runtime_id, 0, "人物持有的任务物品不应继续留在地点。")
	_expect_true(failures, _has_succeeded_task_job(character, &"move"), "取件链必须包含实际成功的移动 Job。")
	_expect_true(failures, _has_succeeded_task_job(character, &"organization_task_pickup"), "取件必须由专用成功 Job 完成。")

	var save_service: RefCounted = SAVE_SCRIPT.new()
	var restored_result: Dictionary = save_service.restore_from_envelope(save_service.create_envelope(world, context["catalog"]), context["catalog"])
	_expect_true(failures, restored_result.get("errors", []).is_empty(), "取件后的活动任务承诺应可存档恢复。")
	if restored_result.get("errors", []).is_empty():
		var restored: WorldState = restored_result["world_state"]
		var restored_character: Variant = restored.characters.get_character(character.runtime_id)
		_expect_equal(failures, restored_character.decision_state.organization_task_commitments[0].stage, &"return_to_target", "读档后应保留返程阶段。")
		var query: RefCounted = QUERY_SCRIPT.new(restored, context["calendar"], context["catalog"])
		var detail: RefCounted = query.get_character_detail(character.runtime_id)
		_expect_equal(failures, detail.organization_task_commitments.size(), 1, "人物详情应显示任务承诺。")
		detail.organization_task_commitments[0]["stage"] = "tampered"
		_expect_equal(failures, query.get_character_detail(character.runtime_id).organization_task_commitments[0]["stage"], "return_to_target", "修改承诺快照不得回写权威状态。")
	return failures


func _new_context(failures: Array[String], seed: int) -> Dictionary:
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		failures.append("M3.5配置加载失败：%s" % " | ".join(config_result.errors))
		return {}
	var catalog: ConfigCatalog = config_result.catalog
	var calendar := CalendarService.new()
	var errors: Array[String] = calendar.load_tables(catalog.get_file_path(&"calendar_years"), catalog.get_file_path(&"calendar_months"))
	var world := WorldState.new()
	world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	errors.append_array(BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog))
	if not errors.is_empty():
		failures.append("M3.5建局失败：%s" % " | ".join(errors))
		return {}
	return {"calendar": calendar, "catalog": catalog, "orchestrator": ORCHESTRATOR_SCRIPT.new(world, calendar, catalog), "world": world}


func _advance_to_active_decision(orchestrator: RefCounted) -> void:
	# 结算前置（DEC-002）让组织任务链整体提前一拍：决策起草月 → 次月即激活并发布任务。
	# 因此只跑 1 个月 + start_month 即进入"发布/回应"相位窗；跑 2 个月会错过回应（任务已 in_progress）。
	_run_month(orchestrator)
	orchestrator.start_month()


func _run_month(orchestrator: RefCounted) -> void:
	orchestrator.start_month()
	_finish_current_month(orchestrator, 6)


func _finish_current_month(orchestrator: RefCounted, phase_count: int) -> void:
	for _phase_index: int in range(phase_count):
		orchestrator.run_next_phase()


func _has_succeeded_task_job(character: Variant, job_type: StringName) -> bool:
	for job: Variant in character.decision_state.jobs:
		if job.job_type == job_type and job.source_organization_task_runtime_id > 0 and job.status == &"succeeded":
			return true
	return false


func _count_event_type(events: Array[DomainEvent], event_type: StringName) -> int:
	var result := 0
	for event: DomainEvent in events:
		if event.event_type == event_type:
			result += 1
	return result


func _expect_true(failures: Array[String], actual: bool, message: String) -> void:
	if not actual:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
