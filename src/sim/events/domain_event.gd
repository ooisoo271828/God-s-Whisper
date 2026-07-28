class_name DomainEvent
extends RefCounted

var event_id: int = 0
var event_type: StringName = &""
var world_tick: int = 0
var actor_ids: PackedInt64Array = PackedInt64Array()
var target_ids: PackedInt64Array = PackedInt64Array()
var source_command_id: int = 0
var direct_cause_event_ids: PackedInt64Array = PackedInt64Array()
var result_code: StringName = &""
var structured_payload: Dictionary = {}
var order_key: StableOrderKey


func to_canonical_dict() -> Dictionary:
	return {
		"actor_ids": Array(actor_ids),
		"direct_cause_event_ids": Array(direct_cause_event_ids),
		"event_id": event_id,
		"event_type": String(event_type),
		"order_key": {} if order_key == null else order_key.to_canonical_dict(),
		"result_code": String(result_code),
		"source_command_id": source_command_id,
		"structured_payload": structured_payload.duplicate(true),
		"target_ids": Array(target_ids),
		"world_tick": world_tick,
	}
