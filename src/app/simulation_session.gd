class_name SimulationSession
extends RefCounted

const WORLD_BOOTSTRAP_SERVICE_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const SIMULATION_ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")
const WORLD_SAVE_SERVICE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")
const SIMULATION_HEALTH_AUDIT_SERVICE_SCRIPT := preload("res://src/sim/diagnostics/simulation_health_audit_service.gd")
const COMBAT_DEFINITION_SCRIPT := preload("res://src/sim/combat/combat_definition_service.gd")
const ASSET_TRANSFER_SCRIPT := preload("res://src/sim/economy/asset_transfer_service.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")
const DC := preload("res://src/sim/divine/divine_command.gd")
const DIVINE_INTERVENTION_SERVICE_SCRIPT := preload("res://src/sim/divine/divine_intervention_service.gd")

var _world_state: WorldState
var _query_service: QueryService
var _calendar_service: CalendarService
var _config_service: ConfigService
var _config_catalog: ConfigCatalog
var _command_processor: CommandProcessor
var _orchestrator: RefCounted


func initialize(world_seed: int = 0) -> Array[String]:
	SGS.clear_path_cache()  # 确定性铁律：路径缓存是 static 性能优化，必须按 session 隔离（跨 session 复用会污染后续模拟）
	_command_processor = null
	_orchestrator = null
	_world_state = WorldState.new()
	_calendar_service = CalendarService.new()
	_config_service = ConfigService.new()
	var errors: Array[String] = []
	var config_result := _config_service.load_default_manifest()
	if config_result.is_success():
		_config_catalog = config_result.catalog
	else:
		errors.append_array(config_result.errors)
	if errors.is_empty():
		errors.append_array(_calendar_service.load_tables(
			_config_catalog.get_file_path(&"calendar_years"),
			_config_catalog.get_file_path(&"calendar_months")
		))
	if errors.is_empty():
		_world_state.initialize(world_seed, _config_catalog.data_version, _config_catalog.manifest_hash)
		_world_state.combat_enabled = true  # 真实模拟开启自动战斗（固定场景测试直接用 WorldState 则保持关闭）
		_world_state.combat_service.set_definitions(COMBAT_DEFINITION_SCRIPT.new(_config_catalog))
		_world_state.combat_service.set_assets(ASSET_TRANSFER_SCRIPT.new(_config_catalog))
		errors.append_array(WORLD_BOOTSTRAP_SERVICE_SCRIPT.new().bootstrap(_world_state, _config_catalog))
	if errors.is_empty():
		_command_processor = CommandProcessor.new(_world_state)
		_orchestrator = SIMULATION_ORCHESTRATOR_SCRIPT.new(_world_state, _calendar_service, _config_catalog)
	elif _world_state != null:
		_world_state.is_initialized = false
	_query_service = QueryService.new(_world_state, _calendar_service, _config_catalog)
	return errors


func reset(world_seed: int) -> Array[String]:
	return initialize(world_seed)


func save_game(path: String) -> Array[String]:
	if not is_initialized() or _config_catalog == null:
		return ["模拟会话尚未初始化，不能存档。"]
	return WORLD_SAVE_SERVICE_SCRIPT.new().save_to_file(path, _world_state, _config_catalog)


func load_game(path: String) -> Array[String]:
	SGS.clear_path_cache()  # 确定性铁律：路径缓存按 session 隔离（读档也重新开始，避免复用旧世界填充的缓存）
	var config_service := ConfigService.new()
	var config_result := config_service.load_default_manifest()
	if not config_result.is_success():
		return config_result.errors
	var catalog: ConfigCatalog = config_result.catalog
	var calendar := CalendarService.new()
	var errors: Array[String] = calendar.load_tables(
		catalog.get_file_path(&"calendar_years"),
		catalog.get_file_path(&"calendar_months")
	)
	if not errors.is_empty():
		return errors
	var load_result: Dictionary = WORLD_SAVE_SERVICE_SCRIPT.new().load_from_file(path, catalog)
	errors.append_array(load_result.get("errors", []))
	if not errors.is_empty():
		return errors
	var restored_world: WorldState = load_result.get("world_state")
	if restored_world == null:
		return ["读档没有返回有效世界状态。"]
	_config_service = config_service
	_config_catalog = catalog
	_calendar_service = calendar
	_world_state = restored_world
	_world_state.combat_enabled = true  # 真实模拟读档后保持自动战斗开启
	_world_state.combat_service.set_definitions(COMBAT_DEFINITION_SCRIPT.new(catalog))
	_world_state.combat_service.set_assets(ASSET_TRANSFER_SCRIPT.new(catalog))
	_command_processor = CommandProcessor.new(_world_state)
	_orchestrator = SIMULATION_ORCHESTRATOR_SCRIPT.new(_world_state, _calendar_service, _config_catalog)
	_query_service = QueryService.new(_world_state, _calendar_service, _config_catalog)
	return []


func is_initialized() -> bool:
	return _world_state != null and _world_state.is_initialized


func get_world_overview() -> WorldOverviewSnapshot:
	assert(_query_service != null, "SimulationSession must be initialized before querying.")
	return _query_service.get_world_overview()


func advance_sim_ticks(delta_sim_ticks: int) -> bool:
	return submit_advance_time(delta_sim_ticks).is_accepted()


func create_advance_time_command(delta_sim_ticks: int) -> SimulationCommand:
	if not is_initialized():
		return null
	var command := SimulationCommand.new()
	command.command_id = _world_state.allocate_runtime_id()
	command.command_type = CommandProcessor.COMMAND_ADVANCE_TIME
	command.issuer_id = RuntimeIdAllocator.INVALID_RUNTIME_ID
	command.created_at_tick = _world_state.absolute_sim_tick
	command.expected_state_versions = {"time": _world_state.time_state_version}
	command.payload = {"delta_sim_ticks": delta_sim_ticks}
	command.order_key = StableOrderKey.new()
	command.order_key.due_sim_tick = command.created_at_tick
	command.order_key.simulation_phase_priority = 0
	command.order_key.event_type_priority = 10
	command.order_key.source_runtime_id = command.issuer_id
	command.order_key.creation_sequence = _world_state.allocate_creation_sequence()
	return command


func submit_advance_time(delta_sim_ticks: int) -> CommandExecutionResult:
	return submit_command(create_advance_time_command(delta_sim_ticks))


func submit_command(command: SimulationCommand) -> CommandExecutionResult:
	if _command_processor == null:
		var result := CommandExecutionResult.new()
		result.command = command
		result.validation = CommandValidationResult.new()
		result.validation.reject(&"session_not_initialized")
		return result
	return _command_processor.execute(command)


## 神灵干预提交接口（MVP 总纲 §6.11 / 神灵干预文档）
## 仅在月末暂停（paused_at_month_end，即月报后的神灵安排窗口）接受；月中不可提交。
## intervention_type ∈ {drop_item, wound}，payload 视类型携带参数。
## 命令进入 pending 队列，下月 start_month 时由 orchestrator 应用，只改变世界前提。
func submit_divine_intervention(intervention_type: StringName, payload: Dictionary) -> CommandExecutionResult:
	var result := CommandExecutionResult.new()
	var command: DC = DC.new()
	command.command_id = allocate_runtime_id()
	command.created_sim_tick = _world_state.absolute_sim_tick
	command.intervention_type = intervention_type
	if intervention_type == DC.TYPE_DROP_ITEM:
		command.item_definition_id = StringName(payload.get("item_definition_id", ""))
		command.target_cell_runtime_id = int(payload.get("target_cell_runtime_id", 0))
	elif intervention_type == DC.TYPE_WOUND:
		command.target_character_runtime_id = int(payload.get("target_character_runtime_id", 0))
	else:
		result.validation = CommandValidationResult.new()
		result.validation.reject(&"divine_unknown_intervention_type")
		return result
	result.validation = CommandValidationResult.new()
	if _world_state == null or not _world_state.is_initialized:
		result.validation.reject(&"session_not_initialized")
		return result
	if _world_state.flow_state.status != &"paused_at_month_end":
		result.validation.reject(&"divine_window_closed")
		return result
	if not command.is_valid_shape():
		result.validation.reject(&"divine_invalid_command_shape")
		return result
	var divine_service: RefCounted = DIVINE_INTERVENTION_SERVICE_SCRIPT.new(_config_catalog)
	var error_code: StringName = &""
	if intervention_type == DC.TYPE_DROP_ITEM:
		error_code = divine_service.validate_drop_item(_world_state, command.item_definition_id, command.target_cell_runtime_id)
	elif intervention_type == DC.TYPE_WOUND:
		error_code = divine_service.validate_wound(_world_state, command.target_character_runtime_id)
	if not error_code.is_empty():
		result.validation.reject(error_code)
		return result
	divine_service.enqueue(_world_state, command)
	result.validation.accept()
	var event := DomainEvent.new()
	event.event_id = allocate_runtime_id()
	event.event_type = &"divine_intervention_queued"
	event.world_tick = _world_state.absolute_sim_tick
	event.source_command_id = command.command_id
	event.result_code = &"divine_command_queued"
	event.structured_payload = {
		"divine_command_id": command.command_id,
		"intervention_type": String(intervention_type),
		"item_definition_id": String(command.item_definition_id),
		"target_cell_runtime_id": command.target_cell_runtime_id,
		"target_character_runtime_id": command.target_character_runtime_id,
	}
	event.order_key = StableOrderKey.new()
	event.order_key.due_sim_tick = event.world_tick
	event.order_key.simulation_phase_priority = _world_state.flow_state.phase_index
	event.order_key.event_type_priority = 12
	event.order_key.source_runtime_id = 0
	event.order_key.creation_sequence = _world_state.allocate_creation_sequence()
	_world_state.event_store.append(event)
	result.add_event(event)
	return result


func allocate_runtime_id() -> int:
	if _world_state == null:
		return RuntimeIdAllocator.INVALID_RUNTIME_ID
	return _world_state.allocate_runtime_id()


func draw_random_u32(stream_name: StringName) -> int:
	if _world_state == null:
		return -1
	return _world_state.draw_random_u32(stream_name)


func get_random_stream_state_snapshot() -> Dictionary:
	if _world_state == null or _world_state.random_streams == null:
		return {}
	return _world_state.random_streams.get_state_snapshot()


func calculate_state_hash() -> String:
	if _world_state == null or _config_catalog == null:
		return ""
	return StateHashService.new().calculate(_world_state, _config_catalog)


func get_world_state_reference() -> Variant:
	# 只读诊断访问：供健康审计与测试使用，调用方不得修改权威状态
	return _world_state


func get_config_catalog() -> Variant:
	# 只读诊断访问：供探针/测试实例化需要 config catalog 的服务（如阶段书掌握统计）
	return _config_catalog


## M6 玩家循环：神灵安排窗口是否开放（月末暂停时可提交针对下月的干预命令）
func is_divine_window_open() -> bool:
	if _world_state == null or _world_state.flow_state == null:
		return false
	return _world_state.flow_state.status == &"paused_at_month_end"


## M6 玩家循环：可投放物品库（供 UI 下拉选择）
func get_droppable_item_library() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if _config_catalog == null:
		return result
	for row: Dictionary in _config_catalog.get_csv_rows(&"divine_drop_item_library"):
		var did: String = row.get("item_definition_id", "")
		if did.is_empty():
			continue
		result.append({
			"item_definition_id": did,
			"display_name": String(row.get("display_name", did)),
		})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["display_name"]) < String(b["display_name"]))
	return result


## M6 玩家循环：当前已提交、待下月 start_month 应用的神灵命令（只读展示）
func get_pending_divine_commands() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if _world_state == null:
		return result
	for cmd: Variant in _world_state.pending_divine_commands:
		result.append({
			"intervention_type": String(cmd.intervention_type),
			"item_definition_id": String(cmd.item_definition_id),
			"target_cell_runtime_id": int(cmd.target_cell_runtime_id),
			"target_character_runtime_id": int(cmd.target_character_runtime_id),
		})
	return result


func start_month() -> CommandExecutionResult:
	if _orchestrator == null:
		return _make_uninitialized_result()
	return _orchestrator.start_month()


func run_next_simulation_phase() -> CommandExecutionResult:
	if _orchestrator == null:
		return _make_uninitialized_result()
	return _orchestrator.run_next_phase()


func get_flow_control_state() -> Dictionary:
	if _world_state == null or _world_state.flow_state == null:
		return {}
	return {
		"last_error_code": _world_state.flow_state.last_error_code,
		"month_index": _world_state.flow_state.month_index,
		"month_start_sim_tick": _world_state.flow_state.month_start_sim_tick,
		"next_month_sim_tick": _world_state.flow_state.next_month_sim_tick,
		"phase_id": _world_state.flow_state.phase_id,
		"phase_index": _world_state.flow_state.phase_index,
		"state_version": _world_state.flow_state.state_version,
		"status": _world_state.flow_state.status,
	}


func get_simulation_flow_snapshot(control_state: Dictionary = {}) -> RefCounted:
	return _query_service.get_simulation_flow_snapshot(control_state)


func get_map_overview() -> RefCounted:
	return _query_service.get_map_overview()


func get_map_cell_detail(cell_runtime_id: int) -> RefCounted:
	return _query_service.get_map_cell_detail(cell_runtime_id)


func get_location_detail(location_runtime_id: int) -> RefCounted:
	return _query_service.get_location_detail(location_runtime_id)


func get_character_summaries() -> Array[RefCounted]:
	return _query_service.get_character_summaries()


func get_alive_character_count() -> int:
	return _query_service.get_alive_character_count()


func get_character_detail(character_runtime_id: int) -> RefCounted:
	return _query_service.get_character_detail(character_runtime_id)


func get_organization_summaries() -> Array[RefCounted]:
	return _query_service.get_organization_summaries()


func get_organization_detail(organization_runtime_id: int) -> RefCounted:
	return _query_service.get_organization_detail(organization_runtime_id)


func get_month_summary(month_index: int) -> RefCounted:
	return _query_service.get_month_summary(month_index)


func get_formatted_event_log(limit: int = 32) -> PackedStringArray:
	return _query_service.get_formatted_event_log(limit)


func get_world_event_feed(months: int = 12) -> RefCounted:
	return _query_service.get_world_event_feed(months)


func get_character_activity_history(character_runtime_id: int, months: int = 12) -> RefCounted:
	return _query_service.get_character_activity_history(character_runtime_id, months)


func get_simulation_health_report(months: int = 24) -> Dictionary:
	assert(is_initialized(), "SimulationSession must be initialized before auditing.")
	return SIMULATION_HEALTH_AUDIT_SERVICE_SCRIPT.new().build_report(self, months)


func _make_uninitialized_result() -> CommandExecutionResult:
	var result := CommandExecutionResult.new()
	result.validation = CommandValidationResult.new()
	result.validation.reject(&"session_not_initialized")
	return result
