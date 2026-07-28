class_name SimulationSession
extends RefCounted

var _world_state: WorldState
var _query_service: QueryService
var _calendar_service: CalendarService
var _config_service: ConfigService
var _config_catalog: ConfigCatalog
var _command_processor: CommandProcessor


func initialize(world_seed: int = 0) -> Array[String]:
	_command_processor = null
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
		_command_processor = CommandProcessor.new(_world_state)
	_query_service = QueryService.new(_world_state, _calendar_service, _config_catalog)
	return errors


func reset(world_seed: int) -> Array[String]:
	return initialize(world_seed)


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
