class_name CombatInstance
extends RefCounted

# Combat state machine
enum State { PENDING, ACTIVE, FINISHED }
enum Skill {
	NONE,
	LIGHT_ATTACK,    # 80% ATK, fast
	HEAVY_ATTACK,    # 150% ATK, slow
	PRECISE_STRIKE,  # 120% ATK, ignores defense bonus
	DEFENSIVE_STANCE # 60% ATK, +30% defense
}

# Formula: damage = max(1, attacker_attack * skill_mult - defender_defense * reduction)
const FIXED_POINT_SCALE: int = 100
const RETREAT_HP_THRESHOLD: int = 30  # 30% max_hp
const SURRENDER_HP_THRESHOLD: int = 10  # 10% max_hp（降到10%让更多战斗打到归零，正常死人）
const LOOT_ITEM_COUNT: int = 2  # Max items looted after combat
const DEFENSE_REDUCTION_PERCENT: int = 50  # 防御只抵消 50% 攻击（减法公式减伤系数）

# 境界战斗属性表（一版基本合理数值：境界差距=碾压，同级有来有回）
const REALM_COMBAT_ATTRIBUTES: Dictionary = {
	&"realm_fetal_breath": {"max_hp": 60, "attack": 8, "defense": 6, "speed": 10},
	&"realm_qi_refining": {"max_hp": 90, "attack": 14, "defense": 10, "speed": 12},
	&"realm_foundation": {"max_hp": 130, "attack": 20, "defense": 14, "speed": 14},
	&"realm_zifu": {"max_hp": 180, "attack": 28, "defense": 19, "speed": 16},
}

# Skill definitions: {mult, defense_penalty_pct, speed_mod, cooldown}
const SKILL_DEFS: Dictionary = {
	Skill.LIGHT_ATTACK: {"mult": 80, "def_penalty": 0, "speed_mod": 0, "name": "轻击"},
	Skill.HEAVY_ATTACK: {"mult": 150, "def_penalty": 0, "speed_mod": -20, "name": "重击"},
	Skill.PRECISE_STRIKE: {"mult": 120, "def_penalty": 50, "speed_mod": 10, "name": "精准打击"},
	Skill.DEFENSIVE_STANCE: {"mult": 60, "def_penalty": 0, "speed_mod": 0, "name": "防御姿态"},
}

var runtime_id: int = 0
var state: State = State.PENDING
var participants: Array[Dictionary] = []
var tick_count: int = 0
var combat_log: Array[Dictionary] = []
var initiator_runtime_id: int = 0
var target_runtime_id: int = 0
var _world_state_ref: WeakRef
var loot_results: Array[Dictionary] = []


func _init(combat_runtime_id: int, initiator_id: int, target_id: int, ws: Variant) -> void:
	runtime_id = combat_runtime_id
	initiator_runtime_id = initiator_id
	target_runtime_id = target_id
	_world_state_ref = weakref(ws) if ws != null else null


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
	var world_state: Variant = _get_world_state()
	if world_state == null:
		return {}
	var char_state: Variant = world_state.characters.get_character(character_runtime_id)
	if char_state == null or char_state.decision_state == null or char_state.decision_state.personality == null:
		return {}
	var effective: Dictionary = char_state.decision_state.personality.get_effective_values()
	var risk: int = int(effective.get("risk_taking", 50))
	var attrs: Dictionary = REALM_COMBAT_ATTRIBUTES.get(char_state.realm_definition_id, REALM_COMBAT_ATTRIBUTES[&"realm_fetal_breath"])
	return {
		"runtime_id": character_runtime_id,
		"name": char_state.display_name,
		"realm_id": String(char_state.realm_definition_id),
		"max_hp": int(attrs["max_hp"]),
		"current_hp": int(attrs["max_hp"]),
		"attack": int(attrs["attack"]),
		"defense": int(attrs["defense"]),
		"speed": int(attrs["speed"]),
		"skill": Skill.NONE,
		"skill_cooldown": 0,
		"skill_target": 0,
		"is_defending": false,
		"is_incapacitated": false,
		"risk_taking": risk,
	}


func start() -> bool:
	if participants.size() < 2:
		return false
	state = State.ACTIVE
	tick_count = 0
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

	# Reduce cooldowns
	for p: Dictionary in participants:
		p["skill_cooldown"] = maxi(0, int(p["skill_cooldown"]) - 1)

	# Select and resolve actions
	for p: Dictionary in alive:
		_select_skill(p)
	alive.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var a_spd: int = int(a["speed"]) + SKILL_DEFS.get(int(a["skill"]), {}).get("speed_mod", 0)
		var b_spd: int = int(b["speed"]) + SKILL_DEFS.get(int(b["skill"]), {}).get("speed_mod", 0)
		if a_spd != b_spd: return a_spd > b_spd
		return int(a["runtime_id"]) < int(b["runtime_id"])
	)
	for attacker: Dictionary in alive:
		var skill: int = int(attacker["skill"])
		if skill == Skill.NONE:
			continue
		var target: Dictionary = _find_target(attacker)
		if target.is_empty():
			continue
		match skill:
			Skill.LIGHT_ATTACK, Skill.HEAVY_ATTACK, Skill.PRECISE_STRIKE:
				_resolve_skill(attacker, target, skill)
			Skill.DEFENSIVE_STANCE:
				attacker["is_defending"] = true
				combat_log.append({"tick": tick_count, "actor_id": attacker["runtime_id"], "skill": skill, "msg": "%s 进入防御姿态" % attacker["name"]})
		attacker["skill_cooldown"] = 2

	var still_alive: Array[Dictionary] = []
	for p: Dictionary in participants:
		if not bool(p["is_incapacitated"]):
			still_alive.append(p)
	if still_alive.size() <= 1:
		_finish(&"last_man_standing")
	return true


func _select_skill(p: Dictionary) -> void:
	var hp_pct: int = int(p["current_hp"]) * FIXED_POINT_SCALE / maxi(1, int(p["max_hp"]))
	p["is_defending"] = false
	if hp_pct <= SURRENDER_HP_THRESHOLD:
		p["skill"] = Skill.NONE
		_resolve_surrender(p)
		return
	if hp_pct <= RETREAT_HP_THRESHOLD:
		_resolve_retreat(p)
		return
	if int(p["skill_cooldown"]) > 0:
		p["skill"] = Skill.LIGHT_ATTACK
		return
	if bool(p.get("last_skill_was_heavy", false)):
		p["skill"] = Skill.LIGHT_ATTACK
		p["last_skill_was_heavy"] = false
	else:
		var risk: int = int(p["risk_taking"])
		if risk >= 60:
			p["skill"] = Skill.HEAVY_ATTACK
			p["last_skill_was_heavy"] = true
		elif risk >= 40:
			p["skill"] = Skill.PRECISE_STRIKE if tick_count % 2 == 0 else Skill.LIGHT_ATTACK
		else:
			p["skill"] = Skill.DEFENSIVE_STANCE if int(p["current_hp"]) * 100 / maxi(1, int(p["max_hp"])) < 60 else Skill.LIGHT_ATTACK


func _find_target(attacker: Dictionary) -> Dictionary:
	for p: Dictionary in participants:
		if int(p["runtime_id"]) != int(attacker["runtime_id"]) and not bool(p["is_incapacitated"]):
			return p
	return {}


func _resolve_skill(attacker: Dictionary, defender: Dictionary, skill: int) -> void:
	var defs: Dictionary = SKILL_DEFS.get(skill, {})
	var mult: int = defs.get("mult", 100)
	var def_penalty: int = defs.get("def_penalty", 0)
	var skill_name: String = defs.get("name", "攻击")
	var atk: int = int(attacker["attack"])
	var dfn: int = int(defender["defense"])
	var def_bonus: int = 50 if bool(defender["is_defending"]) else 0
	var effective_def: int = dfn * (DEFENSE_REDUCTION_PERCENT - def_penalty + def_bonus) / FIXED_POINT_SCALE
	var raw_damage: int = atk * mult / FIXED_POINT_SCALE - effective_def
	var damage: int = maxi(1, raw_damage)
	defender["current_hp"] = maxi(0, int(defender["current_hp"]) - damage)
	if int(defender["current_hp"]) <= 0:
		defender["is_incapacitated"] = true
		# 致死判定：按境界差给概率（碾压易致死、同级小概率、弱者几乎不致死）
		_maybe_mark_fatal(attacker, defender)
	var msg: String = "%s 使用%s攻击 %s，造成 %d 伤害" % [attacker["name"], skill_name, defender["name"], damage]
	if bool(defender["is_incapacitated"]):
		msg += "，%s 失去战斗能力" % defender["name"]
	combat_log.append({"tick": tick_count, "actor_id": attacker["runtime_id"], "skill": skill, "damage": damage, "target_id": defender["runtime_id"], "msg": msg})


func _maybe_mark_fatal(attacker: Dictionary, defender: Dictionary) -> void:
	var rank_gap: int = _realm_rank(StringName(attacker["realm_id"])) - _realm_rank(StringName(defender["realm_id"]))
	var fatal_chance := 10
	if rank_gap >= 2:
		fatal_chance = 60
	elif rank_gap == 1:
		fatal_chance = 35
	var world_state: Variant = _get_world_state()
	if world_state != null:
		var roll: int = world_state.draw_random_u32(&"combat") % 100
		if roll < fatal_chance:
			defender["fatal"] = true


func _realm_rank(realm_id: StringName) -> int:
	match realm_id:
		&"realm_zifu": return 4
		&"realm_foundation": return 3
		&"realm_qi_refining": return 2
		_: return 1


func _resolve_retreat(p: Dictionary) -> void:
	# 撤退成功率：同级同速基准 40%；速度差与境界差修正（战力越低越难逃，从 40% 往下修正）
	var escape_chance := 40
	var opponent: Dictionary = _find_target(p)
	if not opponent.is_empty():
		escape_chance += int(p["speed"]) - int(opponent["speed"])
		escape_chance += (_realm_rank(StringName(p["realm_id"])) - _realm_rank(StringName(opponent["realm_id"]))) * 10
	escape_chance = clampi(escape_chance, 10, 60)
	var stream_name: StringName = &"combat"
	var world_state: Variant = _get_world_state()
	if world_state != null:
		var roll: int = world_state.draw_random_u32(stream_name) % 100
		var success: bool = roll < escape_chance
		if success:
			p["is_incapacitated"] = true
			combat_log.append({"tick": tick_count, "actor_id": p["runtime_id"], "msg": "%s 成功撤退" % p["name"]})
		else:
			# 撤退失败：暴露背后挨打（不进入防御），下一回合仍可再逃但承受全额伤害
			p["is_defending"] = false
			combat_log.append({"tick": tick_count, "actor_id": p["runtime_id"], "msg": "%s 撤退失败，暴露破绽" % p["name"]})
	else:
		p["is_defending"] = true


func _resolve_surrender(p: Dictionary) -> void:
	p["is_incapacitated"] = true
	combat_log.append({"tick": tick_count, "actor_id": p["runtime_id"], "msg": "%s 投降" % p["name"]})


func _finish(reason: StringName) -> void:
	state = State.FINISHED
	var winner: Dictionary = get_winner()
	var world_state: Variant = _get_world_state()
	for p: Dictionary in participants:
		var char_state: Variant = world_state.characters.get_character(int(p["runtime_id"])) if world_state != null else null
		if char_state == null:
			continue
		char_state.vital_state.max_hp = int(p["max_hp"])
		char_state.vital_state.current_hp = int(p["current_hp"])
		if bool(p["is_incapacitated"]):
			char_state.vital_state.health = maxi(0, char_state.vital_state.health - 30)
			char_state.vital_state.injury_severity = mini(100, char_state.vital_state.injury_severity + 40)
			# Loot items from losers
			if not winner.is_empty() and int(winner["runtime_id"]) != int(p["runtime_id"]):
				_loot_items(int(winner["runtime_id"]), int(p["runtime_id"]))
	combat_log.append({"tick": tick_count, "msg": "战斗结束：%s" % reason})


func _loot_items(winner_id: int, loser_id: int) -> void:
	var world_state: Variant = _get_world_state()
	if world_state == null:
		return
	var gained: Array[int] = []
	var dropped: Array[int] = []
	var count := 0
	for item: Variant in world_state.items.get_items_owned_by(loser_id):
		if count >= LOOT_ITEM_COUNT:
			break
		item.owner_character_runtime_id = winner_id
		item.claimant_kind = &"character"
		item.claimant_runtime_id = winner_id
		gained.append(item.runtime_id)
		count += 1
	# Remaining items drop to loser's location
	var loser_char: Variant = world_state.characters.get_character(loser_id)
	if loser_char != null:
		for item: Variant in world_state.items.get_items_owned_by(loser_id):
			if not gained.has(item.runtime_id):
				dropped.append(item.runtime_id)
				item.owner_character_runtime_id = 0
				item.location_runtime_id = loser_char.location_runtime_id
				item.claimant_kind = &"unowned"
				item.claimant_runtime_id = 0
	if not gained.is_empty():
		combat_log.append({"tick": tick_count, "msg": "胜利者获得 %d 件物品" % gained.size()})
		loot_results.append({"winner_id": winner_id, "loser_id": loser_id, "gained_ids": gained, "dropped_ids": dropped})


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


func _get_world_state() -> Variant:
	return null if _world_state_ref == null else _world_state_ref.get_ref()


func to_canonical_dict() -> Dictionary:
	return {
		"runtime_id": runtime_id,
		"state": state,
		"initiator_runtime_id": initiator_runtime_id,
		"target_runtime_id": target_runtime_id,
		"tick_count": tick_count,
		"participants": participants.duplicate(),
		"combat_log": combat_log.duplicate(),
		"loot_results": loot_results.duplicate(),
	}


static func restore_from_canonical(data: Dictionary, ws: Variant) -> Variant:
	# 从存档恢复战斗实例（含参与者当前HP、胜负状态等）
	var instance := CombatInstance.new(
		int(data.get("runtime_id", 0)),
		int(data.get("initiator_runtime_id", 0)),
		int(data.get("target_runtime_id", 0)),
		ws
	)
	instance.state = int(data.get("state", State.PENDING))
	instance.tick_count = int(data.get("tick_count", 0))
	instance.participants.assign(data.get("participants", []))
	instance.combat_log.assign(data.get("combat_log", []))
	instance.loot_results.assign(data.get("loot_results", []))
	return instance
