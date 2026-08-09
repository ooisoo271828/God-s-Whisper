class_name CombatService
extends RefCounted

const COMBAT_INSTANCE_SCRIPT := preload("res://src/sim/combat/combat_instance.gd")

var _instances: Dictionary = {}  # runtime_id -> CombatInstance
var _next_instance_id: int = 1
var _definitions: RefCounted  # CombatDefinitionService（session 注入，读档后重建）
var _assets: RefCounted  # AssetTransferService（session 注入，读档后重建；战利品保管转移唯一入口）


## 注入后必须回灌到已存在实例：读档时 restore_from_canonical_array 先于 session 注入执行，
## 只设服务字段会让"进行中的战斗"永远拿不到定义/资产服务（历史遗留漏洞，此处一并收口）。
func set_definitions(definitions: RefCounted) -> void:
	_definitions = definitions
	for instance_id: int in _sorted_instance_ids():
		_instances[instance_id].set_definitions(definitions)


func get_definitions() -> RefCounted:
	return _definitions


func set_assets(assets: RefCounted) -> void:
	_assets = assets
	for instance_id: int in _sorted_instance_ids():
		_instances[instance_id].set_assets(assets)


func initiate_combat(initiator_runtime_id: int, target_runtime_id: int, world_state: Variant, plunder_target_definition_id: StringName = &"") -> int:
	var instance := COMBAT_INSTANCE_SCRIPT.new(_next_instance_id, initiator_runtime_id, target_runtime_id, world_state)
	instance.set_definitions(_definitions)
	instance.set_assets(_assets)
	instance.set_plunder_target(plunder_target_definition_id)
	_next_instance_id += 1
	instance.add_participant(initiator_runtime_id)
	instance.add_participant(target_runtime_id)
	if not instance.start():
		return 0
	_instances[instance.runtime_id] = instance
	return instance.runtime_id


## 确定性铁律：Dictionary 迭代顺序不保证，战斗推进/结算/序列化一律按 runtime_id 升序遍历。
func _sorted_instance_ids() -> Array[int]:
	var ids: Array[int] = []
	for raw_id: Variant in _instances.keys():
		ids.append(int(raw_id))
	ids.sort()
	return ids


func process_all_combat_ticks(max_ticks: int = 10) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	for instance_id: int in _sorted_instance_ids():
		var instance: Variant = _instances[instance_id]
		if instance.is_finished():
			continue
		for _tick in range(max_ticks):
			instance.process_tick()
			if instance.is_finished():
				results.append(_finish_result(instance))
				break
	return results


## 挑战点并入战斗实例（7D）：一次性快进结算，不进入常驻 _instances。
## npc_dict：挑战 NPC 参与者字典（由调用方按挑战难度/境界构造）。
## 返回 _finish_result 同构结果；NPC 侧不落 loot（挑战奖励由调用方按胜负发放）。
func resolve_challenge_combat(character_runtime_id: int, npc_dict: Dictionary, world_state: Variant) -> Dictionary:
	var instance := COMBAT_INSTANCE_SCRIPT.new(-1, character_runtime_id, int(npc_dict.get("runtime_id", -2)), world_state)
	instance.set_definitions(_definitions)
	instance.set_assets(_assets)
	instance.add_participant(character_runtime_id)
	instance.add_npc_participant(npc_dict)
	if not instance.start():
		return {}
	var guard: int = 0
	while not instance.is_finished() and guard < 600:
		instance.process_tick()
		guard += 1
	return _finish_result(instance)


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
	for instance_id: int in _sorted_instance_ids():
		if not _instances[instance_id].is_finished():
			count += 1
	return count


func get_instance(combat_runtime_id: int) -> Variant:
	return _instances.get(combat_runtime_id)


func to_canonical_array() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for instance_id: int in _sorted_instance_ids():
		result.append(_instances[instance_id].to_canonical_dict())
	return result


func restore_from_canonical_array(data: Array, world_state: Variant) -> void:
	# 从存档恢复全部战斗实例（含进行中的实例，保证存读档确定性）
	_instances.clear()
	_next_instance_id = 1
	for raw: Dictionary in data:
		var instance: Variant = COMBAT_INSTANCE_SCRIPT.restore_from_canonical(raw, world_state)
		if instance == null or int(instance.runtime_id) <= 0:
			continue
		instance.set_definitions(_definitions)
		instance.set_assets(_assets)
		_instances[int(instance.runtime_id)] = instance
		_next_instance_id = maxi(_next_instance_id, int(instance.runtime_id) + 1)
