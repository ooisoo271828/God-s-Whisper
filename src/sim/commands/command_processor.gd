class_name CommandProcessor
extends RefCounted

const COMMAND_ADVANCE_TIME: StringName = &"advance_time"
const EVENT_TIME_ADVANCED: StringName = &"time_advanced"
const EVENT_COMMAND_REJECTED: StringName = &"command_rejected"

var _world_state: WorldState


func _init(world_state: WorldState) -> void:
	_world_state = world_state


func execute(command: SimulationCommand) -> CommandExecutionResult:
	var result := CommandExecutionResult.new()
	result.command = command
	result.validation = _validate(command)
	if result.validation.is_accepted:
		result.add_event(_apply_advance_time(command))
	else:
		result.add_event(_create_rejection_event(command, result.validation))
	if result.event != null:
		_world_state.event_store.append(result.event)
	return result


func _validate(command: SimulationCommand) -> CommandValidationResult:
	var validation := CommandValidationResult.new()
	if command == null:
		validation.reject(&"null_command")
		return validation
	if command.command_id <= 0:
		validation.reject(&"invalid_command_id")
	elif _world_state.event_store.has_event(command.command_id):
		validation.reject(&"command_id_already_in_use")
	elif command.command_id >= _world_state.runtime_id_allocator.next_runtime_id:
		validation.reject(&"unallocated_command_id")
	elif _world_state.event_store.has_source_command_id(command.command_id):
		validation.reject(&"duplicate_command_id")
	if command.command_type != COMMAND_ADVANCE_TIME:
		validation.reject(&"unknown_command_type")
	if command.issuer_id != RuntimeIdAllocator.INVALID_RUNTIME_ID:
		validation.reject(&"invalid_system_issuer")
	if not command.target_ids.is_empty():
		validation.reject(&"unexpected_targets")
	if command.created_at_tick != _world_state.absolute_sim_tick:
		validation.reject(&"stale_created_at_tick")
	if command.order_key == null:
		validation.reject(&"missing_order_key")
	else:
		if command.order_key.due_sim_tick != command.created_at_tick:
			validation.reject(&"invalid_due_tick")
		if command.order_key.simulation_phase_priority != 0 or command.order_key.event_type_priority != 10:
			validation.reject(&"invalid_command_priority")
		if command.order_key.source_runtime_id != command.issuer_id:
			validation.reject(&"invalid_order_source")
		if command.order_key.creation_sequence <= 0 or command.order_key.creation_sequence > _world_state.creation_sequence:
			validation.reject(&"invalid_creation_sequence")
	_validate_expected_versions(command, validation)
	_validate_payload(command, validation)
	for cause_event_id: int in command.cause_refs:
		if not _world_state.event_store.has_event(cause_event_id):
			validation.reject(&"unknown_cause_event")
	validation.accept()
	return validation


func _validate_expected_versions(command: SimulationCommand, validation: CommandValidationResult) -> void:
	if command.expected_state_versions.size() != 1 or not command.expected_state_versions.has("time"):
		validation.reject(&"invalid_expected_versions")
		return
	if not command.expected_state_versions["time"] is int:
		validation.reject(&"invalid_expected_versions")
		return
	if command.expected_state_versions["time"] != _world_state.time_state_version:
		validation.reject(&"stale_time_version")


func _validate_payload(command: SimulationCommand, validation: CommandValidationResult) -> void:
	if command.payload.size() != 1 or not command.payload.has("delta_sim_ticks"):
		validation.reject(&"invalid_payload_shape")
		return
	if not command.payload["delta_sim_ticks"] is int:
		validation.reject(&"invalid_delta_type")
		return
	if int(command.payload["delta_sim_ticks"]) <= 0:
		validation.reject(&"invalid_delta_value")
	elif _world_state.absolute_sim_tick > 9223372036854775807 - int(command.payload["delta_sim_ticks"]):
		validation.reject(&"time_overflow")


func _apply_advance_time(command: SimulationCommand) -> DomainEvent:
	var from_tick := _world_state.absolute_sim_tick
	var delta_sim_ticks: int = command.payload["delta_sim_ticks"]
	if not _world_state.apply_time_advance(delta_sim_ticks):
		var validation := CommandValidationResult.new()
		validation.reject(&"time_advance_failed")
		return _create_rejection_event(command, validation)
	var event := _create_event_base(command, EVENT_TIME_ADVANCED, &"time_advanced", 20)
	event.world_tick = _world_state.absolute_sim_tick
	event.structured_payload = {
		"delta_sim_ticks": delta_sim_ticks,
		"from_tick": from_tick,
		"time_state_version": _world_state.time_state_version,
		"to_tick": _world_state.absolute_sim_tick,
	}
	return event


func _create_rejection_event(command: SimulationCommand, validation: CommandValidationResult) -> DomainEvent:
	var event := _create_event_base(command, EVENT_COMMAND_REJECTED, validation.result_code, 90)
	event.structured_payload = {
		"command_type": "" if command == null else String(command.command_type),
		"error_codes": validation.get_error_code_strings(),
	}
	return event


func _create_event_base(command: SimulationCommand, event_type: StringName, result_code: StringName, event_priority: int) -> DomainEvent:
	var event := DomainEvent.new()
	event.event_id = _world_state.allocate_runtime_id()
	event.event_type = event_type
	event.world_tick = _world_state.absolute_sim_tick
	event.source_command_id = 0 if command == null else command.command_id
	event.result_code = result_code
	if command != null:
		event.target_ids = command.target_ids.duplicate()
		if command.issuer_id > 0:
			event.actor_ids.append(command.issuer_id)
		if event_type != EVENT_COMMAND_REJECTED:
			event.direct_cause_event_ids = command.cause_refs.duplicate()
	event.order_key = StableOrderKey.new()
	event.order_key.due_sim_tick = event.world_tick
	event.order_key.simulation_phase_priority = 0
	event.order_key.event_type_priority = event_priority
	event.order_key.source_runtime_id = 0 if command == null else command.issuer_id
	event.order_key.creation_sequence = _world_state.allocate_creation_sequence()
	return event
