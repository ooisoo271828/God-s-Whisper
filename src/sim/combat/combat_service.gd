class_name CombatService
extends RefCounted

const COMBAT_INSTANCE_SCRIPT := preload("res://src/sim/combat/combat_instance.gd")

var _instances: Dictionary = {}  # runtime_id -> CombatInstance
var _next_instance_id: int = 1


func initiate_combat(initiator_runtime_id: int, target_runtime_id: int, world_state: Variant) -> int:
	var instance := COMBAT_INSTANCE_SCRIPT.new(_next_instance_id, initiator_runtime_id, target_runtime_id, world_state)
	_next_instance_id += 1
	instance.add_participant(initiator_runtime_id)
	instance.add_participant(target_runtime_id)
	if not instance.start():
		return 0
	_instances[instance.runtime_id] = instance
	return instance.runtime_id


func process_all_combat_ticks(max_ticks: int = 10) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	for instance: Variant in _instances.values():
		if instance.is_finished():
			continue
		for _tick in range(max_ticks):
			instance.process_tick()
			if instance.is_finished():
				results.append(_finish_result(instance))
				break
	return results


func _finish_result(instance: Variant) -> Dictionary:
	var winner: Dictionary = instance.get_winner()
	var logs: Array = instance.combat_log.duplicate()
	var loot: Array = instance.loot_results.duplicate()
	var fatal_ids: Array[int] = []
	for participant: Dictionary in instance.participants:
		if bool(participant.get("fatal", false)):
			fatal_ids.append(int(participant["runtime_id"]))
	return {
		"combat_runtime_id": instance.runtime_id,
		"winner_runtime_id": int(winner.get("runtime_id", 0)),
		"winner_name": String(winner.get("name", "")),
		"fatal_runtime_ids": fatal_ids,
		"tick_count": instance.tick_count,
		"log": logs,
		"loot_results": loot,
	}


func get_active_combat_count() -> int:
	var count := 0
	for instance: Variant in _instances.values():
		if not instance.is_finished():
			count += 1
	return count


func get_instance(combat_runtime_id: int) -> Variant:
	return _instances.get(combat_runtime_id)


func to_canonical_array() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for instance: Variant in _instances.values():
		result.append(instance.to_canonical_dict())
	return result
