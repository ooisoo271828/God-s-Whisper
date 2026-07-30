class_name CombatInstance
extends RefCounted

# Combat state machine
enum State { PENDING, ACTIVE, FINISHED }
enum Action { NONE, ATTACK, DEFEND, RETREAT, SURRENDER }

# Formula: damage = max(1, attacker_attack * skill_mult - defender_defense * reduction)
const BASE_SKILL_MULT: int = 100  # 100% = 1.0x in fixed-point
const BASE_DEFENSE_REDUCTION: int = 50  # 50% = 0.5x in fixed-point
const RETREAT_HP_THRESHOLD: int = 30  # 30% max_hp
const SURRENDER_HP_THRESHOLD: int = 20  # 20% max_hp
const FIXED_POINT_SCALE: int = 100

var runtime_id: int = 0
var state: State = State.PENDING
var participants: Array[Dictionary] = []  # [{runtime_id, name, hp, atk, def, spd, action, action_target}]
var tick_count: int = 0
var combat_log: Array[Dictionary] = []  # [{tick, actor_id, action, damage, target_id, hp_after, msg}]
var initiator_runtime_id: int = 0
var target_runtime_id: int = 0
var world_state: Variant  # weak reference


func _init(combat_runtime_id: int, initiator_id: int, target_id: int, ws: Variant) -> void:
	runtime_id = combat_runtime_id
	initiator_runtime_id = initiator_id
	target_runtime_id = target_id
	world_state = ws


func add_participant(character_runtime_id: int) -> bool:
	for p: Dictionary in participants:
		if int(p["runtime_id"]) == character_runtime_id:
			return false
	var char_dict: Dictionary = _get_character_dict(character_runtime_id)
	if char_dict.is_empty():
		return false
	participants.append(char_dict)
	return true


func _get_character_dict(character_runtime_id: int) -> Dictionary:
	if world_state == null:
		return {}
	var char_state: Variant = world_state.characters.get_character(character_runtime_id)
	if char_state == null:
		return {}
	var vital: Dictionary = char_state.vital_state
	return {
		"runtime_id": character_runtime_id,
		"name": char_state.display_name,
		"max_hp": vital.max_hp,
		"current_hp": vital.current_hp,
		"attack": vital.attack,
		"defense": vital.defense,
		"speed": vital.speed,
		"action": Action.NONE,
		"action_target": 0,
		"is_defending": false,
		"is_incapacitated": false,
	}


func start() -> bool:
	if participants.size() < 2:
		return false
	state = State.ACTIVE
	tick_count = 0
	# Sort by speed descending for initial action order
	participants.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["speed"]) > int(b["speed"])
	)
	combat_log.append({"tick": 0, "msg": "战斗开始：%s vs %s" % [participants[0]["name"], participants[1]["name"]]})
	return true


func process_tick() -> bool:
	if state != State.ACTIVE:
		return false
	tick_count += 1
	var alive: Array[Dictionary] = []
	for p: Dictionary in participants:
		if not bool(p["is_incapacitated"]):
			alive.append(p)
	if alive.size() <= 1:
		_finish(&"last_man_standing")
		return true

	# Each alive participant auto-selects action
	for p: Dictionary in alive:
		_select_action(p)

	# Resolve actions in speed order
	alive.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["speed"]) > int(b["speed"])
	)
	for attacker: Dictionary in alive:
		var action: int = int(attacker["action"])
		if action == Action.NONE:
			continue
		var target: Dictionary = _find_target(attacker)
		if target.is_empty():
			continue
		match action:
			Action.ATTACK:
				_resolve_attack(attacker, target)
			Action.DEFEND:
				attacker["is_defending"] = true
				combat_log.append({"tick": tick_count, "actor_id": attacker["runtime_id"], "msg": "%s 进入防御" % attacker["name"]})
			Action.RETREAT:
				_resolve_retreat(attacker)
			Action.SURRENDER:
				_resolve_surrender(attacker)

	# Recheck: only one side alive?
	var still_alive: Array[Dictionary] = []
	for p: Dictionary in participants:
		if not bool(p["is_incapacitated"]):
			still_alive.append(p)
	if still_alive.size() <= 1:
		_finish(&"last_man_standing")
	return true


func _select_action(p: Dictionary) -> void:
	var hp_pct: int = int(p["current_hp"]) * FIXED_POINT_SCALE / maxi(1, int(p["max_hp"]))
	if bool(p["is_defending"]):
		p["is_defending"] = false
	if hp_pct <= SURRENDER_HP_THRESHOLD:
		p["action"] = Action.SURRENDER
		p["action_target"] = 0
	elif hp_pct <= RETREAT_HP_THRESHOLD:
		p["action"] = Action.RETREAT
		p["action_target"] = 0
	else:
		p["action"] = Action.ATTACK
		p["action_target"] = 0


func _find_target(attacker: Dictionary) -> Dictionary:
	for p: Dictionary in participants:
		if int(p["runtime_id"]) != int(attacker["runtime_id"]) and not bool(p["is_incapacitated"]):
			return p
	return {}


func _resolve_attack(attacker: Dictionary, defender: Dictionary) -> void:
	var atk: int = int(attacker["attack"])
	var dfn: int = int(defender["defense"])
	var reduction: int = BASE_DEFENSE_REDUCTION + (50 if bool(defender["is_defending"]) else 0)
	var raw_damage: int = atk * BASE_SKILL_MULT / FIXED_POINT_SCALE - dfn * reduction / FIXED_POINT_SCALE
	var damage: int = maxi(1, raw_damage)
	defender["current_hp"] = maxi(0, int(defender["current_hp"]) - damage)
	if int(defender["current_hp"]) <= 0:
		defender["is_incapacitated"] = true
	var msg: String = "%s 攻击 %s，造成 %d 伤害" % [attacker["name"], defender["name"], damage]
	if bool(defender["is_incapacitated"]):
		msg += "，%s 失去战斗能力" % defender["name"]
	combat_log.append({"tick": tick_count, "actor_id": attacker["runtime_id"], "action": "attack", "damage": damage, "target_id": defender["runtime_id"], "msg": msg})


func _resolve_retreat(p: Dictionary) -> void:
	var roll: int = randi() % 100
	var success: bool = roll < 50 + int(p["speed"]) * 2
	if success:
		p["is_incapacitated"] = true
		combat_log.append({"tick": tick_count, "actor_id": p["runtime_id"], "msg": "%s 成功撤退" % p["name"]})
	else:
		p["is_defending"] = true
		combat_log.append({"tick": tick_count, "actor_id": p["runtime_id"], "msg": "%s 撤退失败" % p["name"]})


func _resolve_surrender(p: Dictionary) -> void:
	p["is_incapacitated"] = true
	combat_log.append({"tick": tick_count, "actor_id": p["runtime_id"], "msg": "%s 投降" % p["name"]})


func _finish(reason: StringName) -> void:
	state = State.FINISHED
	# Sync final HP back to world state
	for p: Dictionary in participants:
		var char_state: Variant = world_state.characters.get_character(int(p["runtime_id"])) if world_state != null else null
		if char_state != null:
			char_state.vital_state.current_hp = int(p["current_hp"])
			if bool(p["is_incapacitated"]):
				char_state.vital_state.health = maxi(0, char_state.vital_state.health - 30)
				char_state.vital_state.injury_severity = mini(100, char_state.vital_state.injury_severity + 40)
	combat_log.append({"tick": tick_count, "msg": "战斗结束：%s" % reason})


func is_finished() -> bool:
	return state == State.FINISHED


func get_winner() -> Dictionary:
	for p: Dictionary in participants:
		if not bool(p["is_incapacitated"]):
			return p
	return {}


func get_losers() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for p: Dictionary in participants:
		if bool(p["is_incapacitated"]):
			result.append(p)
	return result


func to_canonical_dict() -> Dictionary:
	return {
		"runtime_id": runtime_id,
		"state": state,
		"initiator_runtime_id": initiator_runtime_id,
		"target_runtime_id": target_runtime_id,
		"tick_count": tick_count,
		"participants": participants.duplicate(),
		"combat_log": combat_log.duplicate(),
	}
