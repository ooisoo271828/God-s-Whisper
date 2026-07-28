class_name CommandExecutionResult
extends RefCounted

var command: SimulationCommand
var validation: CommandValidationResult
var event: DomainEvent
var events: Array[DomainEvent] = []


func add_event(value: DomainEvent) -> void:
	if value == null:
		return
	events.append(value)
	event = value


func is_accepted() -> bool:
	return validation != null and validation.is_accepted
