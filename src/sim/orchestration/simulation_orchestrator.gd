class_name SimulationOrchestrator
extends RefCounted

const ORGANIZATION_PLANNING_SCRIPT := preload("res://src/sim/systems/phases/organization_planning_system.gd")
const CHARACTER_PLANNING_SCRIPT := preload("res://src/sim/systems/phases/character_planning_system.gd")
const JOB_SCHEDULER_SCRIPT := preload("res://src/sim/systems/phases/job_scheduler.gd")
const INTERACTION_RESOLVER_SCRIPT := preload("res://src/sim/systems/phases/interaction_resolver.gd")
const COGNITION_UPDATE_SCRIPT := preload("res://src/sim/systems/phases/cognition_update_system.gd")
const HISTORY_SCRIPT := preload("res://src/sim/systems/phases/history_system.gd")
const DIVINE_INTERVENTION_SCRIPT := preload("res://src/sim/divine/divine_intervention_service.gd")
const NODE_LIFECYCLE_SCRIPT := preload("res://src/sim/economy/node_lifecycle_service.gd")
const COMBAT_STATE_SERVICE_SCRIPT := preload("res://src/sim/combat/combat_state_service.gd")

const COMMAND_START_MONTH: StringName = &"start_month"
const COMMAND_RUN_PHASE: StringName = &"run_simulation_phase"
const PHASE_IDS: Array[StringName] = [
	&"organization_planning",
	&"character_planning",
	&"job_scheduling",
	&"interaction_resolution",
	&"cognition_update",
	&"history",
]
## job_scheduling 在 PHASE_IDS / _phase_systems 中的下标。
## 月初结算钩子要复用同一个 JobScheduler 实例（共享缓存与事件队列），故此处固定引用。
const JOB_PHASE_INDEX := 2

var _world_state: WorldState
var _calendar_service: CalendarService
var _config_catalog: ConfigCatalog
var _phase_systems: Array[RefCounted] = []
var _node_lifecycle_service: RefCounted
var _combat_state_service: RefCounted


func _init(world_state: WorldState, calendar_service: CalendarService, config_catalog: ConfigCatalog) -> void:
	_world_state = world_state
	_calendar_service = calendar_service
	_config_catalog = config_catalog
	_phase_systems = [
		ORGANIZATION_PLANNING_SCRIPT.new(config_catalog, _calendar_service),
		CHARACTER_PLANNING_SCRIPT.new(_calendar_service, config_catalog),
		JOB_SCHEDULER_SCRIPT.new(config_catalog),
		INTERACTION_RESOLVER_SCRIPT.new(config_catalog),
		COGNITION_UPDATE_SCRIPT.new(),
		HISTORY_SCRIPT.new(),
	]
	_node_lifecycle_service = NODE_LIFECYCLE_SCRIPT.new(config_catalog)
	_combat_state_service = COMBAT_STATE_SERVICE_SCRIPT.new(config_catalog)


func create_start_month_command() -> SimulationCommand:
	var command := _create_command_base(COMMAND_START_MONTH, 30)
	command.payload = {"expected_month_index": _world_state.flow_state.month_index}
	return command


func create_run_phase_command() -> SimulationCommand:
	var flow: Variant = _world_state.flow_state
	var command := _create_command_base(COMMAND_RUN_PHASE, 40 + flow.phase_index)
	command.payload = {
		"expected_month_index": flow.month_index,
		"expected_phase_id": String(flow.phase_id),
		"expected_phase_index": flow.phase_index,
		"target_next_month_tick": flow.next_month_sim_tick,
	}
	return command


func start_month() -> CommandExecutionResult:
	return execute(create_start_month_command())


func run_next_phase() -> CommandExecutionResult:
	return execute(create_run_phase_command())


func execute(command: SimulationCommand) -> CommandExecutionResult:
	var result := CommandExecutionResult.new()
	result.command = command
	result.validation = _validate(command)
	if not result.validation.is_accepted:
		_append_event(result, _make_event(command, &"command_rejected", result.validation.result_code, 90, {
			"command_type": "" if command == null else String(command.command_type),
			"error_codes": result.validation.get_error_code_strings(),
		}))
		return result
	if command.command_type == COMMAND_START_MONTH:
		_apply_start_month(command, result)
	else:
		_apply_run_phase(command, result)
	return result


func replace_phase_system_for_testing(phase_index: int, system: RefCounted) -> bool:
	if phase_index < 0 or phase_index >= _phase_systems.size() or system == null:
		return false
	_phase_systems[phase_index] = system
	return true


func _create_command_base(command_type: StringName, event_priority: int) -> SimulationCommand:
	var command := SimulationCommand.new()
	command.command_id = _world_state.allocate_runtime_id()
	command.command_type = command_type
	command.issuer_id = RuntimeIdAllocator.INVALID_RUNTIME_ID
	command.created_at_tick = _world_state.absolute_sim_tick
	command.expected_state_versions = {
		"flow": _world_state.flow_state.state_version,
		"time": _world_state.time_state_version,
	}
	command.order_key = StableOrderKey.new()
	command.order_key.due_sim_tick = command.created_at_tick
	command.order_key.simulation_phase_priority = _world_state.flow_state.phase_index
	command.order_key.event_type_priority = event_priority
	command.order_key.source_runtime_id = command.issuer_id
	command.order_key.creation_sequence = _world_state.allocate_creation_sequence()
	return command


func _validate(command: SimulationCommand) -> CommandValidationResult:
	var validation := CommandValidationResult.new()
	if command == null:
		validation.reject(&"null_command")
		return validation
	if command.command_id <= 0 or command.command_id >= _world_state.runtime_id_allocator.next_runtime_id:
		validation.reject(&"invalid_command_id")
	elif _world_state.event_store.has_event(command.command_id) or _world_state.event_store.has_source_command_id(command.command_id):
		validation.reject(&"duplicate_command_id")
	if command.command_type != COMMAND_START_MONTH and command.command_type != COMMAND_RUN_PHASE:
		validation.reject(&"unknown_flow_command")
	if command.issuer_id != RuntimeIdAllocator.INVALID_RUNTIME_ID or not command.target_ids.is_empty():
		validation.reject(&"invalid_flow_command_scope")
	if command.created_at_tick != _world_state.absolute_sim_tick:
		validation.reject(&"stale_created_at_tick")
	if command.order_key == null or command.order_key.due_sim_tick != command.created_at_tick:
		validation.reject(&"invalid_order_key")
	if command.expected_state_versions.size() != 2:
		validation.reject(&"invalid_expected_versions")
	elif command.expected_state_versions.get("flow") != _world_state.flow_state.state_version:
		validation.reject(&"stale_flow_version")
	elif command.expected_state_versions.get("time") != _world_state.time_state_version:
		validation.reject(&"stale_time_version")
	if command.command_type == COMMAND_START_MONTH:
		_validate_start_month(command, validation)
	elif command.command_type == COMMAND_RUN_PHASE:
		_validate_run_phase(command, validation)
	validation.accept()
	return validation


func _validate_start_month(command: SimulationCommand, validation: CommandValidationResult) -> void:
	var flow: Variant = _world_state.flow_state
	if flow.status != &"idle" and flow.status != &"paused_at_month_end":
		validation.reject(&"month_already_started")
	if command.payload.size() != 1 or command.payload.get("expected_month_index") != flow.month_index:
		validation.reject(&"invalid_month_expectation")
	if _calendar_service.get_next_month_start_tick(_world_state.absolute_sim_tick) <= _world_state.absolute_sim_tick:
		validation.reject(&"invalid_month_boundary")


func _validate_run_phase(command: SimulationCommand, validation: CommandValidationResult) -> void:
	var flow: Variant = _world_state.flow_state
	if flow.status != &"in_month":
		validation.reject(&"month_not_running")
	if command.payload.size() != 4:
		validation.reject(&"invalid_phase_payload")
		return
	if command.payload.get("expected_month_index") != flow.month_index:
		validation.reject(&"stale_month_index")
	if command.payload.get("expected_phase_index") != flow.phase_index or String(command.payload.get("expected_phase_id")) != String(flow.phase_id):
		validation.reject(&"stale_phase")
	if command.payload.get("target_next_month_tick") != flow.next_month_sim_tick:
		validation.reject(&"stale_month_boundary")
	if flow.phase_index < 0 or flow.phase_index >= PHASE_IDS.size():
		validation.reject(&"invalid_phase_index")
	if _world_state.absolute_sim_tick > flow.next_month_sim_tick:
		validation.reject(&"month_boundary_passed")


func _apply_start_month(command: SimulationCommand, result: CommandExecutionResult) -> void:
	var flow: Variant = _world_state.flow_state
	flow.month_start_sim_tick = _calendar_service.get_current_month_start_tick(_world_state.absolute_sim_tick)
	flow.next_month_sim_tick = _calendar_service.get_next_month_start_tick(_world_state.absolute_sim_tick)
	flow.phase_index = 0
	flow.phase_id = PHASE_IDS[0]
	flow.status = &"in_month"
	flow.last_error_code = &""
	flow.state_version += 1
	# DEC-002 吞吐修复（作业结算前置 = 相位重排）：月初先结算上月在跑的作业，再进入本月规划。
	# 背景：仿真时钟只在月末整月推进，而作业推进原先只发生在 job_scheduling 相位，
	# 该相位又排在 character_planning 之后 —— 于是「本月完成 → 下月才重新规划 → 再下月才推进」，
	# 每个有意义行为固定吃掉 2 个墙钟月，六成人力长期沉在相位空转里。
	# 提到月初钩子后，「结算 → 规划 → 派工」在同一个月内闭环，行为节奏直接减半。
	# 注意顺序：结算排在节点生命周期之前，采集耗尽的点当月即可进入冷却，因果不倒置。
	if OS.get_environment("GW_AB_DISABLE_SETTLEMENT") != "1":
		var settlement: Dictionary = _phase_systems[JOB_PHASE_INDEX].settle_running_jobs(_world_state)
		var settlement_errors: Array = settlement.get("errors", [])
		if not settlement_errors.is_empty():
			push_error("月初作业结算异常 month_index=%d errors=%s" % [flow.month_index, settlement_errors])
		_append_phase_domain_events(command, result, _phase_systems[JOB_PHASE_INDEX])
	# 应用月报后神灵窗口提交的 pending 干预命令：只改变下月规划的前提，不指定后续结果。
	var divine_service: RefCounted = DIVINE_INTERVENTION_SCRIPT.new(_config_catalog)
	divine_service.apply_pending(_world_state, command.command_id, result)
	# 节点生命周期（掉落池经济）：冷却到期的枯竭点重置次数并异位置生。
	var lifecycle: Dictionary = _node_lifecycle_service.process_month(_world_state)
	if not lifecycle.get("errors", []).is_empty():
		push_error("节点生命周期异常 month_index=%d errors=%s" % [flow.month_index, lifecycle["errors"]])
	# 技能栏周期调整（战斗重构指令4）：每半年触发一次随机重排（combat 流确定性）。
	if flow.month_index % 6 == 0:
		_rotate_character_loadouts()
	var month_info := _calendar_service.get_current_month_info(_world_state.absolute_sim_tick)
	_append_event(result, _make_event(command, &"month_started", &"month_ready", 30, {
		"day_count": month_info.get("day_count", 0),
		"is_leap_month": month_info.get("is_leap_month", false),
		"month_index": flow.month_index,
		"month_start_sim_tick": flow.month_start_sim_tick,
		"next_month_sim_tick": flow.next_month_sim_tick,
	}))


func _apply_run_phase(command: SimulationCommand, result: CommandExecutionResult) -> void:
	var flow: Variant = _world_state.flow_state
	var phase_index: int = flow.phase_index
	var phase_id: StringName = PHASE_IDS[phase_index]
	flow.status = &"phase_running"
	flow.state_version += 1
	_append_event(result, _make_event(command, &"simulation_phase_started", &"phase_started", 40, {
		"flow_state_version": flow.state_version,
		"month_index": flow.month_index,
		"phase_id": String(phase_id),
		"phase_index": phase_index,
	}))
	var phase_errors: Array[String] = _phase_systems[phase_index].execute(_world_state)
	if not phase_errors.is_empty():
		# 阶段失败会暂停整条流水线，但错误内容此前只沉在事件载荷里，排障需要额外探针才能看到。
		# 直接写 stderr：不污染 stdout 的测试/长跑解析，又能让 headless 运行第一时间暴露原因。
		push_error("阶段执行失败 month=%d phase=%s errors=%s" % [flow.month_index, phase_id, phase_errors])
		flow.status = &"error_paused"
		flow.last_error_code = &"phase_execution_failed"
		flow.state_version += 1
		_append_event(result, _make_event(command, &"simulation_phase_failed", flow.last_error_code, 49, {
			"errors": phase_errors,
			"flow_state_version": flow.state_version,
			"month_index": flow.month_index,
			"phase_id": String(phase_id),
			"phase_index": phase_index,
		}))
		return
	_append_phase_domain_events(command, result, _phase_systems[phase_index])

	flow.state_version += 1
	_append_event(result, _make_event(command, &"simulation_phase_completed", &"phase_completed", 45, {
		"flow_state_version": flow.state_version,
		"month_index": flow.month_index,
		"phase_id": String(phase_id),
		"phase_index": phase_index,
	}))
	if phase_index + 1 < PHASE_IDS.size():
		flow.phase_index += 1
		flow.phase_id = PHASE_IDS[flow.phase_index]
		flow.status = &"in_month"
		return
	_complete_month(command, result)


func _complete_month(command: SimulationCommand, result: CommandExecutionResult) -> void:
	var flow: Variant = _world_state.flow_state
	var from_tick := _world_state.absolute_sim_tick
	var remaining_ticks: int = flow.next_month_sim_tick - from_tick
	if remaining_ticks < 0 or not _world_state.apply_time_advance(remaining_ticks):
		flow.status = &"error_paused"
		flow.last_error_code = &"month_time_advance_failed"
		flow.state_version += 1
		_append_event(result, _make_event(command, &"orchestration_error", flow.last_error_code, 90, {
			"month_index": flow.month_index,
			"target_next_month_tick": flow.next_month_sim_tick,
		}))
		return
	_append_event(result, _make_event(command, &"time_advanced", &"time_advanced", 50, {
		"delta_sim_ticks": remaining_ticks,
		"from_tick": from_tick,
		"month_index": flow.month_index,
		"time_state_version": _world_state.time_state_version,
		"to_tick": _world_state.absolute_sim_tick,
	}))
	var completed_month_index: int = flow.month_index
	flow.month_index += 1
	flow.month_start_sim_tick = _world_state.absolute_sim_tick
	flow.next_month_sim_tick = _world_state.absolute_sim_tick
	flow.phase_index = 0
	flow.phase_id = &"not_started"
	flow.status = &"paused_at_month_end"
	flow.last_error_code = &""
	flow.state_version += 1
	_append_event(result, _make_event(command, &"month_completed", &"month_completed", 60, {
		"completed_month_index": completed_month_index,
		"flow_state_version": flow.state_version,
		"next_month_index": flow.month_index,
		"reached_sim_tick": _world_state.absolute_sim_tick,
	}))
	_append_event(result, _make_event(command, &"simulation_paused_at_month_end", &"month_end_pause", 70, {
		"completed_month_index": completed_month_index,
		"next_month_index": flow.month_index,
		"sim_tick": _world_state.absolute_sim_tick,
	}))


func _make_event(command: SimulationCommand, event_type: StringName, result_code: StringName, priority: int, payload: Dictionary) -> DomainEvent:
	var event := DomainEvent.new()
	event.event_id = _world_state.allocate_runtime_id()
	event.event_type = event_type
	event.world_tick = _world_state.absolute_sim_tick
	event.source_command_id = 0 if command == null else command.command_id
	event.result_code = result_code
	event.structured_payload = payload
	event.order_key = StableOrderKey.new()
	event.order_key.due_sim_tick = event.world_tick
	event.order_key.simulation_phase_priority = _world_state.flow_state.phase_index
	event.order_key.event_type_priority = priority
	event.order_key.source_runtime_id = 0
	event.order_key.creation_sequence = _world_state.allocate_creation_sequence()
	return event


func _append_phase_domain_events(command: SimulationCommand, result: CommandExecutionResult, phase_system: RefCounted) -> void:
	if not phase_system.has_method("drain_domain_event_specs"):
		return
	var event_specs: Array = phase_system.call("drain_domain_event_specs")
	for spec: Dictionary in event_specs:
		var event := _make_event(
			command,
			StringName(spec.get("event_type", "phase_domain_event")),
			StringName(spec.get("result_code", "phase_domain_event_recorded")),
			int(spec.get("priority", 44)),
			spec.get("payload", {})
		)
		event.actor_ids = PackedInt64Array(spec.get("actor_ids", []))
		event.target_ids = PackedInt64Array(spec.get("target_ids", []))
		_append_event(result, event)


func _append_event(result: CommandExecutionResult, event: DomainEvent) -> void:
	_world_state.event_store.append(event)
	result.add_event(event)


## 技能栏周期调整（2026-08-09 战斗重构指令4）：遍历存活角色，低频触发技能组合重排。
func _rotate_character_loadouts() -> void:
	for runtime_id: int in _world_state.characters.get_runtime_ids():
		var character: Variant = _world_state.characters.get_character(runtime_id)
		if character == null or character.life_state != &"alive":
			continue
		_combat_state_service.maybe_rotate_loadout(character, _world_state)
