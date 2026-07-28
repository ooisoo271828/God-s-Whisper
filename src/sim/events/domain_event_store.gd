class_name DomainEventStore
extends RefCounted

var _events: Array[DomainEvent] = []
var _events_by_id: Dictionary = {}
var _source_command_ids: Dictionary = {}


func append(event: DomainEvent) -> bool:
	if event == null or event.event_id <= 0 or _events_by_id.has(event.event_id):
		return false
	_events.append(event)
	_events_by_id[event.event_id] = event
	if event.source_command_id > 0:
		_source_command_ids[event.source_command_id] = true
	return true


func has_event(event_id: int) -> bool:
	return _events_by_id.has(event_id)


func has_source_command_id(command_id: int) -> bool:
	return _source_command_ids.has(command_id)


func get_event_count() -> int:
	return _events.size()


func get_event(event_id: int) -> DomainEvent:
	return _events_by_id.get(event_id) as DomainEvent


func get_recent_events(limit: int) -> Array[DomainEvent]:
	var result: Array[DomainEvent] = []
	if limit <= 0:
		return result
	var first_index := maxi(0, _events.size() - limit)
	for index: int in range(first_index, _events.size()):
		result.append(_events[index])
	return result


func to_canonical_array() -> Array[Dictionary]:
	var sorted_events := _events.duplicate()
	sorted_events.sort_custom(func(left: DomainEvent, right: DomainEvent) -> bool:
		return left.event_id < right.event_id
	)
	var result: Array[Dictionary] = []
	for event: DomainEvent in sorted_events:
		result.append(event.to_canonical_dict())
	return result
