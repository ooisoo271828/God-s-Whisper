class_name CommandExecutionResult
extends RefCounted

var command: SimulationCommand
var validation: CommandValidationResult
var event: DomainEvent


func is_accepted() -> bool:
	return validation != null and validation.is_accepted
