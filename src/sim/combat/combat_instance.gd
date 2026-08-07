class_name CombatInstance
extends RefCounted

# 批次 7 战斗实例（即时回合制，数据驱动）
# 规则（用户确认）：
#   - 无场景空间/走位/射程，进战斗双方每 tick（=1 秒）自动放技能
#   - 可装备技能表（槽位上限随境界），技能按自身 CD 到点释放
#   - 公共 GCD 1 秒：任何主动技能释放后进入 GCD，GCD 期间只能普攻（技能 CD 独立并行）
#   - 统一战斗资源：法力（每 tick 少量回蓝），普攻 0 蓝兜底
#   - 效果：damage（攻防公式）/ heal / control（眩晕跳过行动）/ buff（增防 flat、比例减伤、攻增益）
#   - 被动技能开战即生效（常驻 buff）
#   - 属性（攻防血蓝速）一律从 CombatDefinitionService 按境界读，禁止硬编码
enum State { PENDING, ACTIVE, FINISHED }

const RETREAT_HP_THRESHOLD: int = 30  # 30% max_hp
const SURRENDER_HP_THRESHOLD: int = 10  # 10% max_hp
const LOOT_ITEM_COUNT: int = 2
const DEFENSE_REDUCTION_PERCENT: int = 50  # 防御抵消 50% 攻击（减法公式减伤系数）
const GCD_TICKS: int = 1  # 公共冷却 1 秒
const PASSIVE_BUFF_DURATION: int = 999999  # 被动常驻

var runtime_id: int = 0
var state: State = State.PENDING
var participants: Array[Dictionary] = []
var tick_count: int = 0
var combat_log: Array[Dictionary] = []
var initiator_runtime_id: int = 0
var target_runtime_id: int = 0
var _world_state_ref: WeakRef
var _definitions: RefCounted  # CombatDefinitionService
var loot_results: Array[Dictionary] = []


func _init(combat_runtime_id: int, initiator_id: int, target_id: int, ws: Variant) -> void:
	runtime_id = combat_runtime_id
	initiator_runtime_id = initiator_id
	target_runtime_id = target_id
	_world_state_ref = weakref(ws) if ws != null else null


func set_definitions(definitions: RefCounted) -> void:
	_definitions = definitions


func add_participant(character_runtime_id: int) -> bool:
	for p: Dictionary in participants:
		if int(p["runtime_id"]) == character_runtime_id:
			return false
	var char_dict: Dictionary = _get_character_dict(character_runtime_id)
	if char_dict.is_empty():
		return false
	participants.append(char_dict)
	return true


## 挑战 NPC 参与方：由调用方（wilderness challenge）预构造完整参与者字典直接加入。
## 用于挑战点并入战斗实例——NPC 不是世界角色，无 character 引用。
func add_npc_participant(npc_dict: Dictionary) -> bool:
	if npc_dict.is_empty() or not npc_dict.has("runtime_id"):
		return false
	for p: Dictionary in participants:
		if int(p["runtime_id"]) == int(npc_dict["runtime_id"]):
			return false
	if not npc_dict.has("skills"):
		npc_dict["skills"] = []
	if not npc_dict.has("buffs"):
		npc_dict["buffs"] = []
	if not npc_dict.has("fatal"):
		npc_dict["fatal"] = false
	if not npc_dict.has("gcd_remaining"):
		npc_dict["gcd_remaining"] = 0
	if not npc_dict.has("stun_remaining"):
		npc_dict["stun_remaining"] = 0
	if not npc_dict.has("skill_to_use"):
		npc_dict["skill_to_use"] = &""
	if not npc_dict.has("mana_regen_per_tick"):
		npc_dict["mana_regen_per_tick"] = 0
	participants.append(npc_dict)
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
	var attrs: Dictionary = _attributes_for(char_state.realm_definition_id)
	var skills: Array[Dictionary] = []
	var equipped: Array = char_state.combat_state.equipped_skill_ids if char_state.combat_state != null else []
	for skill_id: StringName in equipped:
		var skill: Dictionary = _definitions.get_skill(skill_id) if _definitions != null else {}
		if skill.is_empty():
			continue
		skills.append({"skill_id": skill_id, "cooldown_remaining": 0})
	return {
		"runtime_id": character_runtime_id,
		"name": char_state.display_name,
		"realm_id": String(char_state.realm_definition_id),
		"max_hp": int(attrs["max_hp"]),
		"current_hp": int(attrs["max_hp"]),
		"attack": int(attrs["attack"]),
		"defense": int(attrs["defense"]),
		"speed": int(attrs["speed"]),
		"max_mana": int(attrs["max_mana"]),
		"current_mana": int(attrs["max_mana"]),
		"mana_regen_per_tick": int(attrs["mana_regen_per_tick"]),
		"skills": skills,
		"gcd_remaining": 0,
		"stun_remaining": 0,
		"buffs": [],  # {type, amount, duration}；同类型取最高不叠加
		"skill_to_use": &"",
		"is_incapacitated": false,
		"fatal": false,
		"risk_taking": risk,
	}


func _attributes_for(realm_id: StringName) -> Dictionary:
	if _definitions != null:
		return _definitions.base_attributes(realm_id)
	# 防御兜底（正常流程 definitions 必由 session 注入）
	return {"max_hp": 60, "attack": 8, "defense": 6, "speed": 10, "max_mana": 20, "mana_regen_per_tick": 1}


func start() -> bool:
	if participants.size() < 2:
		return false
	state = State.ACTIVE
	tick_count = 0
	participants.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var asp: int = int(a["speed"])
		var bsp: int = int(b["speed"])
		if asp != bsp:
			return asp > bsp
		return int(a["runtime_id"]) < int(b["runtime_id"])
	)
	combat_log.append({"tick": 0, "msg": "战斗开始：%s vs %s" % [participants[0]["name"], participants[1]["name"]]})
	_apply_passive_skills()
	return true


## 被动技能开战即生效（常驻 buff）。
func _apply_passive_skills() -> void:
	for p: Dictionary in participants:
		for entry: Dictionary in p["skills"]:
			var skill: Dictionary = _definitions.get_skill(StringName(entry["skill_id"])) if _definitions != null else {}
			if skill.is_empty() or StringName(skill["skill_kind"]) != &"passive":
				continue
			if StringName(skill["effect_type"]) == &"buff":
				_apply_buff(p, StringName(skill["buff_type"]), int(skill["buff_amount"]), PASSIVE_BUFF_DURATION)
				combat_log.append({"tick": tick_count, "actor_id": p["runtime_id"], "skill": String(entry["skill_id"]), "msg": "%s 被动%s生效" % [p["name"], skill.get("display_name", "")]})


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

	# 阶段 1：回蓝 + 减 CD/GCD + buff 计时
	for p: Dictionary in participants:
		if bool(p["is_incapacitated"]):
			continue
		p["current_mana"] = mini(int(p["max_mana"]), int(p["current_mana"]) + int(p["mana_regen_per_tick"]))
		p["gcd_remaining"] = maxi(0, int(p["gcd_remaining"]) - 1)
		p["stun_remaining"] = maxi(0, int(p["stun_remaining"]) - 1)
		for entry: Dictionary in p["skills"]:
			entry["cooldown_remaining"] = maxi(0, int(entry["cooldown_remaining"]) - 1)
		_tick_buffs(p)

	# 阶段 2：选技能
	for p: Dictionary in participants:
		if bool(p["is_incapacitated"]):
			p["skill_to_use"] = &""
			continue
		_select_skill(p)

	# 阶段 3：按 speed + 技能速度修正排序结算
	var order: Array[Dictionary] = []
	for p: Dictionary in participants:
		if not bool(p["is_incapacitated"]) and not StringName(p["skill_to_use"]).is_empty():
			order.append(p)
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var a_spd: int = int(a["speed"]) + _skill_speed_mod(StringName(a["skill_to_use"]))
		var b_spd: int = int(b["speed"]) + _skill_speed_mod(StringName(b["skill_to_use"]))
		if a_spd != b_spd:
			return a_spd > b_spd
		return int(a["runtime_id"]) < int(b["runtime_id"])
	)
	for attacker: Dictionary in order:
		if bool(attacker["is_incapacitated"]):
			continue
		_resolve_action(attacker)

	var still_alive: Array[Dictionary] = []
	for p: Dictionary in participants:
		if not bool(p["is_incapacitated"]):
			still_alive.append(p)
	if still_alive.size() <= 1:
		_finish(&"last_man_standing")
	return true


func _skill_speed_mod(skill_id: StringName) -> int:
	# 即时回合制：无独立技能速度修正，行动顺序按基础速度 + 稳定 tie-breaker
	return 0


## 技能选择：眩晕中无法行动；HP 阈值投降/撤退；GCD 中只能普攻；否则按优先级放可用技能。
func _select_skill(p: Dictionary) -> void:
	var hp_pct: int = int(p["current_hp"]) * 100 / maxi(1, int(p["max_hp"]))
	if hp_pct <= SURRENDER_HP_THRESHOLD:
		p["skill_to_use"] = &""
		_resolve_surrender(p)
		return
	if hp_pct <= RETREAT_HP_THRESHOLD:
		p["skill_to_use"] = &""
		_resolve_retreat(p)
		return
	if int(p["stun_remaining"]) > 0:
		p["skill_to_use"] = &""
		combat_log.append({"tick": tick_count, "actor_id": p["runtime_id"], "msg": "%s 眩晕中无法行动" % p["name"]})
		return
	# GCD 中只能普攻（basic strike CD1 自然形成每 tick 一次行动）
	if int(p["gcd_remaining"]) > 0:
		p["skill_to_use"] = &"skill_basic_strike"
		return
	var basic_id: StringName = &""
	for entry: Dictionary in p["skills"]:
		var skill_id: StringName = StringName(entry["skill_id"])
		if skill_id == &"skill_basic_strike":
			basic_id = skill_id
			continue
		var skill: Dictionary = _definitions.get_skill(skill_id) if _definitions != null else {}
		if skill.is_empty() or StringName(skill["skill_kind"]) != &"active":
			continue
		if int(entry["cooldown_remaining"]) > 0:
			continue
		if int(skill["mana_cost"]) > int(p["current_mana"]):
			continue
		p["skill_to_use"] = skill_id
		return
	# 无可用主动技能 → 普攻兜底（装了就放，没装则用内置基础掌击）
	p["skill_to_use"] = basic_id if not basic_id.is_empty() else &"skill_basic_strike"


func _resolve_action(attacker: Dictionary) -> void:
	var skill_id: StringName = StringName(attacker["skill_to_use"])
	if skill_id.is_empty():
		return
	var skill: Dictionary = _definitions.get_skill(skill_id) if _definitions != null else {}
	if skill.is_empty():
		return
	var target: Dictionary = _find_target(attacker)
	if target.is_empty():
		return
	var mana_cost: int = int(skill["mana_cost"])
	attacker["current_mana"] = maxi(0, int(attacker["current_mana"]) - mana_cost)
	attacker["gcd_remaining"] = GCD_TICKS
	for entry: Dictionary in attacker["skills"]:
		if StringName(entry["skill_id"]) == skill_id:
			entry["cooldown_remaining"] = int(skill["cooldown_ticks"])
			break
	match StringName(skill["effect_type"]):
		&"damage":
			_resolve_damage(attacker, target, skill)
		&"heal":
			_resolve_heal(attacker, skill)
		&"control":
			_resolve_control(attacker, target, skill)
		&"buff":
			_resolve_buff(attacker, target, skill)


func _resolve_damage(attacker: Dictionary, defender: Dictionary, skill: Dictionary) -> void:
	var mult: int = int(skill.get("mult_percent", 100))
	var skill_name: String = String(skill.get("display_name", "攻击"))
	var atk: int = int(attacker["attack"])
	var def_buff := 0
	for buff: Dictionary in defender["buffs"]:
		if StringName(buff["type"]) == &"defense_flat":
			def_buff += int(buff["amount"])
	var dfn: int = int(defender["defense"]) + def_buff
	var effective_def: int = dfn * DEFENSE_REDUCTION_PERCENT / 100
	var raw_damage: int = atk * mult / 100 - effective_def
	raw_damage = maxi(1, raw_damage)
	# 比例减伤
	var reduction := 0
	for buff: Dictionary in defender["buffs"]:
		if StringName(buff["type"]) == &"damage_reduction":
			reduction += int(buff["amount"])
	if reduction > 0:
		raw_damage = maxi(1, raw_damage * (100 - mini(90, reduction)) / 100)
	defender["current_hp"] = maxi(0, int(defender["current_hp"]) - raw_damage)
	var msg: String = "%s 使用%s攻击 %s，造成 %d 伤害" % [attacker["name"], skill_name, defender["name"], raw_damage]
	if int(defender["current_hp"]) <= 0:
		defender["is_incapacitated"] = true
		_maybe_mark_fatal(attacker, defender)
		msg += "，%s 失去战斗能力" % defender["name"]
	combat_log.append({"tick": tick_count, "actor_id": attacker["runtime_id"], "skill": String(skill.get("skill_id", "")), "damage": raw_damage, "target_id": defender["runtime_id"], "msg": msg})


func _resolve_heal(healer: Dictionary, skill: Dictionary) -> void:
	var mult: int = int(skill.get("mult_percent", 100))
	var amount: int = int(healer["attack"]) * mult / 100
	amount = maxi(1, amount)
	var healed: int = mini(amount, int(healer["max_hp"]) - int(healer["current_hp"]))
	healer["current_hp"] = int(healer["current_hp"]) + healed
	combat_log.append({"tick": tick_count, "actor_id": healer["runtime_id"], "skill": String(skill.get("skill_id", "")), "heal": healed, "msg": "%s 使用%s，恢复 %d 生命" % [healer["name"], skill.get("display_name", "治疗"), healed]})


func _resolve_control(attacker: Dictionary, defender: Dictionary, skill: Dictionary) -> void:
	var control_ticks: int = int(skill.get("control_ticks", 1))
	defender["stun_remaining"] = maxi(int(defender["stun_remaining"]), control_ticks)
	combat_log.append({"tick": tick_count, "actor_id": attacker["runtime_id"], "skill": String(skill.get("skill_id", "")), "target_id": defender["runtime_id"], "msg": "%s 使用%s，%s 被眩晕 %d 秒" % [attacker["name"], skill.get("display_name", "控制"), defender["name"], control_ticks]})


func _resolve_buff(attacker: Dictionary, defender: Dictionary, skill: Dictionary) -> void:
	var buff_type: StringName = StringName(skill.get("buff_type", ""))
	var amount: int = int(skill.get("buff_amount", 0))
	var duration: int = int(skill.get("buff_ticks", 0))
	if buff_type.is_empty():
		return
	# 同类型取最高（不叠加）
	_apply_buff(defender, buff_type, amount, duration)
	combat_log.append({"tick": tick_count, "actor_id": attacker["runtime_id"], "skill": String(skill.get("skill_id", "")), "msg": "%s 获得%s增益（%s %d）%d 秒" % [defender["name"], skill.get("display_name", "增益"), String(buff_type), amount, duration]})


func _apply_buff(target: Dictionary, buff_type: StringName, amount: int, duration: int) -> void:
	for buff: Dictionary in target["buffs"]:
		if StringName(buff["type"]) == buff_type:
			buff["amount"] = maxi(int(buff["amount"]), amount)
			buff["duration"] = maxi(int(buff["duration"]), duration)
			return
	target["buffs"].append({"type": String(buff_type), "amount": amount, "duration": duration})


func _tick_buffs(p: Dictionary) -> void:
	var remaining: Array[Dictionary] = []
	for buff: Dictionary in p["buffs"]:
		buff["duration"] = int(buff["duration"]) - 1
		if int(buff["duration"]) > 0:
			remaining.append(buff)
	p["buffs"] = remaining


func _find_target(attacker: Dictionary) -> Dictionary:
	for p: Dictionary in participants:
		if int(p["runtime_id"]) != int(attacker["runtime_id"]) and not bool(p["is_incapacitated"]):
			return p
	return {}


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
	var escape_chance := 40
	var opponent: Dictionary = _find_target(p)
	if not opponent.is_empty():
		escape_chance += int(p["speed"]) - int(opponent["speed"])
		escape_chance += (_realm_rank(StringName(p["realm_id"])) - _realm_rank(StringName(opponent["realm_id"]))) * 10
	escape_chance = clampi(escape_chance, 10, 60)
	var world_state: Variant = _get_world_state()
	if world_state != null:
		var roll: int = world_state.draw_random_u32(&"combat") % 100
		var success: bool = roll < escape_chance
		if success:
			p["is_incapacitated"] = true
			combat_log.append({"tick": tick_count, "actor_id": p["runtime_id"], "msg": "%s 成功撤退" % p["name"]})
		else:
			combat_log.append({"tick": tick_count, "actor_id": p["runtime_id"], "msg": "%s 撤退失败，暴露破绽" % p["name"]})
	else:
		p["is_incapacitated"] = true
		combat_log.append({"tick": tick_count, "actor_id": p["runtime_id"], "msg": "%s 成功撤退" % p["name"]})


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
		char_state.vital_state.max_mana = int(p["max_mana"])
		char_state.vital_state.current_mana = int(p["current_mana"])
		if bool(p["is_incapacitated"]):
			char_state.vital_state.health = maxi(0, char_state.vital_state.health - 30)
			char_state.vital_state.injury_severity = mini(100, char_state.vital_state.injury_severity + 40)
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
		"participants": participants.duplicate(true),
		"combat_log": combat_log.duplicate(true),
		"loot_results": loot_results.duplicate(true),
	}


static func restore_from_canonical(data: Dictionary, ws: Variant) -> Variant:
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
