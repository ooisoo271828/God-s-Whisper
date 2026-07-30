extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")
const SAVE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")
const QUERY_SCRIPT := preload("res://src/sim/queries/query_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var context := _new_context(failures, 3601)
	if context.is_empty():
		return failures
	var world: WorldState = context["world"]
	var organization: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	var orchestrator: RefCounted = context["orchestrator"]
	_run_month(orchestrator)
	_run_month(orchestrator)
	var guard := 0
	while (organization.tasks.is_empty() or organization.tasks[0].status != &"closed") and guard < 24:
		_run_month(orchestrator)
		guard += 1
	_expect_true(failures, not organization.tasks.is_empty(), "默认链应建立宗门任务。")
	if organization.tasks.is_empty():
		return failures
	var task: Variant = organization.tasks[0]
	_expect_true(failures, guard < 24, "默认宗门任务必须在24个月健康门槛内关闭。")
	var slot: Variant = organization.task_participant_slots[0]
	var character: Variant = world.characters.get_character(slot.assigned_character_runtime_id)
	var commitment: Variant = character.decision_state.organization_task_commitments[0]
	var item: Variant = world.items.get_item(task.target_item_runtime_id)
	_expect_equal(failures, task.status, &"closed", "交付、评价、记账后任务应正式关闭。")
	_expect_equal(failures, item.owner_character_runtime_id, 0, "交付后物品不再由人物持有。")
	_expect_equal(failures, item.location_runtime_id, organization.base_location_runtime_id, "交付必须把真实物品放到宗门基地。")
	_expect_equal(failures, commitment.status, &"fulfilled", "完成交付后人物任务承诺应履行。")
	_expect_equal(failures, task.outcome_evaluation.get("result_code"), "objective_fully_completed", "结果评价应独立确认目标完成。")
	_expect_equal(failures, task.responsibility_evaluation.get("result_code"), "no_observable_breach", "责任评价应独立确认无可观察违约。")
	_expect_equal(failures, organization.task_account_entries.size(), 2, "功绩值与贡献点应分别形成不可混淆的账目。")
	_expect_equal(failures, int(organization.merit_value_by_character.get(str(character.runtime_id), 0)), task.base_merit_value, "功绩值余额应匹配结果奖励。")
	_expect_equal(failures, int(organization.contribution_points_by_character.get(str(character.runtime_id), 0)), task.base_contribution_points, "贡献点余额应匹配结果奖励。")
	var decision: Variant = world.organizations.get_decision(task.source_decision_runtime_id)
	_expect_equal(failures, decision.status, &"closed", "来源决议应在任务履行后关闭。")
	_expect_true(failures, _all_reservations_consumed(organization, decision), "决议的授权预留应在履行后全部消费。")
	_expect_true(failures, _has_succeeded_task_job(character, &"organization_task_deliver"), "交付必须由专用成功 Job 完成。")
	_expect_true(failures, _count_event_type(world.event_store.get_recent_events(128), &"organization_task_completed") == 1, "完成交付应产生一次结构化事件。")
	_expect_true(failures, _count_event_type(world.event_store.get_recent_events(128), &"organization_task_evaluated") == 1, "评价记账应产生一次结构化事件。")

	var save_service: RefCounted = SAVE_SCRIPT.new()
	var restored_result: Dictionary = save_service.restore_from_envelope(save_service.create_envelope(world, context["catalog"]), context["catalog"])
	_expect_true(failures, restored_result.get("errors", []).is_empty(), "关闭任务、评价与账目应可存档恢复。")
	if restored_result.get("errors", []).is_empty():
		var restored: WorldState = restored_result["world_state"]
		var query: RefCounted = QUERY_SCRIPT.new(restored, context["calendar"], context["catalog"])
		var detail: RefCounted = query.get_organization_detail(organization.runtime_id)
		_expect_equal(failures, detail.tasks[0]["status"], "closed", "宗门详情应展示关闭任务。")
		_expect_equal(failures, detail.task_account_entries.size(), 2, "宗门详情应展示双账目。")
		detail.task_account_entries[0]["amount"] = 999
		_expect_true(failures, query.get_organization_detail(organization.runtime_id).task_account_entries[0]["amount"] != 999, "修改账目快照不得回写权威状态。")
	return failures


func _new_context(failures: Array[String], seed: int) -> Dictionary:
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		failures.append("M3.6配置加载失败：%s" % " | ".join(config_result.errors))
		return {}
	var catalog: ConfigCatalog = config_result.catalog
	var calendar := CalendarService.new()
	var errors: Array[String] = calendar.load_tables(catalog.get_file_path(&"calendar_years"), catalog.get_file_path(&"calendar_months"))
	var world := WorldState.new()
	world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	errors.append_array(BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog))
	if not errors.is_empty():
		failures.append("M3.6建局失败：%s" % " | ".join(errors))
		return {}
	return {"calendar": calendar, "catalog": catalog, "orchestrator": ORCHESTRATOR_SCRIPT.new(world, calendar, catalog), "world": world}


func _run_month(orchestrator: RefCounted) -> void:
	orchestrator.start_month()
	for _phase_index: int in range(6):
		orchestrator.run_next_phase()


func _all_reservations_consumed(organization: Variant, decision: Variant) -> bool:
	for reservation_runtime_id: int in decision.reservation_runtime_ids:
		var reservation: Variant = null
		for candidate: Variant in organization.reservations:
			if candidate.runtime_id == reservation_runtime_id:
				reservation = candidate
				break
		if reservation == null or reservation.status != &"consumed":
			return false
	return true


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
