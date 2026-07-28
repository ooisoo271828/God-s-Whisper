class_name StableEventQueue
extends RefCounted

var _pending_events: Array[DomainEvent] = []
var _event_ids: Dictionary = {}
var _creation_sequences: Dictionary = {}


func schedule(event: DomainEvent) -> bool:
	if event == null or event.event_id <= 0 or event.order_key == null or event.order_key.creation_sequence <= 0:
		return false
	if _event_ids.has(event.event_id) or _creation_sequences.has(event.order_key.creation_sequence):
		return false
	_pending_events.append(event)
	_event_ids[event.event_id] = true
	_creation_sequences[event.order_key.creation_sequence] = true
	return true


func get_pending_count() -> int:
	return _pending_events.size()


func pop_due(up_to_sim_tick: int) -> Array[DomainEvent]:
	_sort_pending()
	var due: Array[DomainEvent] = []
	var remaining: Array[DomainEvent] = []
	for event: DomainEvent in _pending_events:
		if event.order_key.due_sim_tick <= up_to_sim_tick:
			due.append(event)
			_event_ids.erase(event.event_id)
			_creation_sequences.erase(event.order_key.creation_sequence)
		else:
			remaining.append(event)
	_pending_events = remaining
	return due


func to_canonical_array() -> Array[Dictionary]:
	var sorted := _pending_events.duplicate()
	sorted.sort_custom(func(left: DomainEvent, right: DomainEvent) -> bool:
		return left.order_key.is_before(right.order_key)
	)
	var result: Array[Dictionary] = []
	for event: DomainEvent in sorted:
		result.append(event.to_canonical_dict())
	return result


func _sort_pending() -> void:
	_pending_events.sort_custom(func(left: DomainEvent, right: DomainEvent) -> bool:
		return left.order_key.is_before(right.order_key)
	)
