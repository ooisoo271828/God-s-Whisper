class_name SimulationCommand
extends RefCounted

var command_id: int = 0
var command_type: StringName = &""
var issuer_id: int = 0
var target_ids: PackedInt64Array = PackedInt64Array()
var created_at_tick: int = 0
var expected_state_versions: Dictionary = {}
var payload: Dictionary = {}
var cause_refs: PackedInt64Array = PackedInt64Array()
var order_key: StableOrderKey


func to_canonical_dict() -> Dictionary:
	return {
		"cause_refs": Array(cause_refs),
		"command_id": command_id,
		"command_type": String(command_type),
		"created_at_tick": created_at_tick,
		"expected_state_versions": expected_state_versions.duplicate(true),
		"issuer_id": issuer_id,
		"order_key": {} if order_key == null else order_key.to_canonical_dict(),
		"payload": payload.duplicate(true),
		"target_ids": Array(target_ids),
	}
