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

const HATRED_SCRIPT := preload("res://src/sim/characters/hatred_service.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")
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
var _assets: RefCounted  # AssetTransferService（session 注入；战利品保管转移的唯一权威入口）
var loot_results: Array[Dictionary] = []
var plunder_target_definition_id: StringName = &""  # 抢夺动机目标（由 interaction_resolver 透传，用于处决判定）


func _init(combat_runtime_id: int, initiator_id: int, target_id: int, ws: Variant) -> void:
	runtime_id = combat_runtime_id
	initiator_runtime_id = initiator_id
	target_runtime_id = target_id
	_world_state_ref = weakref(ws) if ws != null else null


func set_definitions(definitions: RefCounted) -> void:
	_definitions = definitions


## 注入资产转移服务：战利品保管转移必须走 AssetTransferService（校验预留/权益/容器），
## 不再直接改写 item 字段，避免与交易/商店/宗门任务出现两套保管语义。
func set_assets(assets: RefCounted) -> void:
	_assets = assets


## 由调用方（interaction_resolver）透传抢夺动机目标，用于“败者失能时是否处决”的判定。
func set_plunder_target(def_id: StringName) -> void:
	plunder_target_definition_id = def_id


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
		# W4（A1/A4/I7）：烘焙掌握进度系数到技能条目，结算时按掌握章数缩放定量效果。
		var coeff: float = 1.0
		if _definitions != null:
			coeff = _definitions.mastery_coefficient(char_state, skill_id)
		skills.append({"skill_id": skill_id, "cooldown_remaining": 0, "mastery_coeff": coeff})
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
		"harm_attitude": int(effective.get("harm_attitude", 50)),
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
				# W4（I7）：被动增益数值随掌握进度系数缩放。
				var coeff: float = float(entry.get("mastery_coeff", 1.0))
				var amount: int = maxi(1, roundi(float(skill["buff_amount"]) * coeff)) if int(skill["buff_amount"]) > 0 else 0
				_apply_buff(p, StringName(skill["buff_type"]), amount, PASSIVE_BUFF_DURATION)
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


## 技能选择（2026-08-09 战斗重构指令2/5）：
##   - 眩晕中无法行动；
##   - HP≤投降阈值 → 投降（保留）；
##   - HP≤撤退阈值 且 装备了撤退技能 → 撤退技能进入候选（撤退不再是全局行动，须装备技能才有）；
##   - GCD 中只能普攻；
##   - 多个主动技能同时可用 → 随机选一个释放（不再固定按 priority 取第一个）。
func _select_skill(p: Dictionary) -> void:
	var hp_pct: int = int(p["current_hp"]) * 100 / maxi(1, int(p["max_hp"]))
	if hp_pct <= SURRENDER_HP_THRESHOLD:
		p["skill_to_use"] = &""
		_resolve_surrender(p)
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
	var available: Array[StringName] = []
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
		var effect_type: StringName = StringName(skill["effect_type"])
		if effect_type == &"retreat":
			# 撤退技能仅在低血量时才触发（装备了才有战场撤退资格）
			if hp_pct <= RETREAT_HP_THRESHOLD:
				available.append(skill_id)
			continue
		available.append(skill_id)
	if available.is_empty():
		# 无可用主动技能 → 普攻兜底（装了就放，没装则用内置基础掌击）
		p["skill_to_use"] = basic_id if not basic_id.is_empty() else &"skill_basic_strike"
		return
	# 多技能可用 → 随机选一个（combat 流保证确定性）
	var world_state: Variant = _get_world_state()
	if world_state != null and available.size() > 1:
		var idx: int = int(world_state.draw_random_u32(&"combat") % available.size())
		p["skill_to_use"] = available[idx]
	else:
		p["skill_to_use"] = available[0]


func _resolve_action(attacker: Dictionary) -> void:
	var skill_id: StringName = StringName(attacker["skill_to_use"])
	if skill_id.is_empty():
		return
	var skill: Dictionary = _definitions.get_skill(skill_id) if _definitions != null else {}
	if skill.is_empty():
		return
	var mana_cost: int = int(skill["mana_cost"])
	attacker["current_mana"] = maxi(0, int(attacker["current_mana"]) - mana_cost)
	attacker["gcd_remaining"] = GCD_TICKS
	for entry: Dictionary in attacker["skills"]:
		if StringName(entry["skill_id"]) == skill_id:
			entry["cooldown_remaining"] = int(skill["cooldown_ticks"])
			break
	var effect_type: StringName = StringName(skill["effect_type"])
	if effect_type == &"retreat":
		# 撤退技能：不依赖目标，掷成功率（低几率/高几率两档由技能表 retreat_success_percent 定义）
		_resolve_retreat_skill(attacker, skill)
		return
	var target: Dictionary = _find_target(attacker)
	if target.is_empty():
		return
	match effect_type:
		&"damage":
			_resolve_damage(attacker, target, skill)
		&"heal":
			_resolve_heal(attacker, skill)
		&"control":
			_resolve_control(attacker, target, skill)
		&"buff":
			_resolve_buff(attacker, target, skill)
		&"special":
			# W17（I6）：玄机类复合技能——按实际填充字段路由到既有结算，避免技能空转（sub0=伤害/sub1=增益）。
			_resolve_special(attacker, target, skill)


## 技能数值波动（2026-08-09 战斗重构指令1）：每次释放技能，数值效果在 ±20% 间随机。
## 覆盖伤害/恢复/控制时长/buff 数值，统一走 combat 随机流保证确定性。
func _roll_multiplier() -> float:
	var world_state: Variant = _get_world_state()
	var base: int = 100
	if world_state != null:
		base = 80 + int(world_state.draw_random_u32(&"combat") % 41)  # 80~120
	return float(base) / 100.0


## W4（I7）：读取参与者技能条目烘焙的掌握进度系数。
func _coeff_of(attacker: Dictionary, skill_id: StringName) -> float:
	for entry: Dictionary in attacker["skills"]:
		if StringName(entry["skill_id"]) == skill_id:
			return float(entry.get("mastery_coeff", 1.0))
	return 1.0


func _resolve_damage(attacker: Dictionary, defender: Dictionary, skill: Dictionary) -> void:
	var coeff: float = _coeff_of(attacker, StringName(skill.get("skill_id", "")))
	var mult: int = roundi(float(skill.get("mult_percent", 100)) * coeff)
	var skill_name: String = String(skill.get("display_name", "攻击"))
	var variance: float = _roll_multiplier()
	var atk: int = int(attacker["attack"])
	var def_buff := 0
	for buff: Dictionary in defender["buffs"]:
		if StringName(buff["type"]) == &"defense_flat":
			def_buff += int(buff["amount"])
	var dfn: int = int(defender["defense"]) + def_buff
	var effective_def: int = dfn * DEFENSE_REDUCTION_PERCENT / 100
	var raw_damage: int = int(float(atk * mult / 100 - effective_def) * variance)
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
		_maybe_execute(defender)
		msg += "，%s 失去战斗能力" % defender["name"]
	combat_log.append({"tick": tick_count, "actor_id": attacker["runtime_id"], "skill": String(skill.get("skill_id", "")), "damage": raw_damage, "target_id": defender["runtime_id"], "msg": msg})


func _resolve_heal(healer: Dictionary, skill: Dictionary) -> void:
	var coeff: float = _coeff_of(healer, StringName(skill.get("skill_id", "")))
	var mult: int = roundi(float(skill.get("mult_percent", 100)) * coeff)
	var variance: float = _roll_multiplier()
	var amount: int = int(float(healer["attack"]) * mult / 100 * variance)
	amount = maxi(1, amount)
	var healed: int = mini(amount, int(healer["max_hp"]) - int(healer["current_hp"]))
	healer["current_hp"] = int(healer["current_hp"]) + healed
	combat_log.append({"tick": tick_count, "actor_id": healer["runtime_id"], "skill": String(skill.get("skill_id", "")), "heal": healed, "msg": "%s 使用%s，恢复 %d 生命" % [healer["name"], skill.get("display_name", "治疗"), healed]})


func _resolve_control(attacker: Dictionary, defender: Dictionary, skill: Dictionary) -> void:
	var variance: float = _roll_multiplier()
	var coeff: float = _coeff_of(attacker, StringName(skill.get("skill_id", "")))
	var control_ticks: int = maxi(1, roundi(float(skill.get("control_ticks", 1)) * coeff * variance))
	defender["stun_remaining"] = maxi(int(defender["stun_remaining"]), control_ticks)
	combat_log.append({"tick": tick_count, "actor_id": attacker["runtime_id"], "skill": String(skill.get("skill_id", "")), "target_id": defender["runtime_id"], "msg": "%s 使用%s，%s 被眩晕 %d 秒" % [attacker["name"], skill.get("display_name", "控制"), defender["name"], control_ticks]})


func _resolve_buff(attacker: Dictionary, defender: Dictionary, skill: Dictionary) -> void:
	var buff_type: StringName = StringName(skill.get("buff_type", ""))
	var variance: float = _roll_multiplier()
	var coeff: float = _coeff_of(attacker, StringName(skill.get("skill_id", "")))
	var base_buff: int = int(skill.get("buff_amount", 0))
	var amount: int = maxi(1, roundi(float(base_buff) * coeff * variance)) if base_buff > 0 else 0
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


## 败者失能时，由对手按 仇恨 / 抢夺动机 / 境界差 / 好杀性格 决定是否追击处决。
## 这是 D 尺（张力必有）与 C 尺（命运分化）的核心杠杆：死亡必须有因果，而非纯随机。
func _maybe_execute(defender: Dictionary) -> void:
	if bool(defender.get("fatal", false)):
		return
	var world_state: Variant = _get_world_state()
	if world_state == null:
		return
	var attacker: Dictionary = _find_target(defender)
	if attacker.is_empty():
		return
	var exec_chance: int = _execution_chance(attacker, defender, world_state)
	if exec_chance <= 0:
		return
	var roll: int = world_state.draw_random_u32(&"combat") % 100
	if roll < exec_chance:
		defender["fatal"] = true
		combat_log.append({"tick": tick_count, "actor_id": int(attacker["runtime_id"]), "msg": "%s 处决了 %s" % [attacker["name"], defender["name"]]})


## 处决概率：因果驱动优先，随机摩擦保持低致死以维护"因果可信"。
## 2026-08-12 二轮下调（60月 combat_defeat 26 人仍偏高）：抢夺 20→12、境界差 40/25→25/15、
## 好杀 10-35→5-20、无动机 5→2；复仇 95→85（冤冤相报亦有放生，仍为最高档因果链）。
func _execution_chance(attacker: Dictionary, defender: Dictionary, world_state: Variant) -> int:
	# 仇恨：高（复仇者多杀仇敌，但留一线生机，避免复仇链滚雪球屠城）
	if HATRED_SCRIPT.has_hatred(world_state, int(attacker["runtime_id"]), int(defender["runtime_id"])):
		return 85
	# 抢夺动机：低（为夺物而战，胜者多留活口夺物，杀人是少数）
	if not plunder_target_definition_id.is_empty():
		return 12
	var rank_gap: int = _realm_rank(StringName(attacker["realm_id"])) - _realm_rank(StringName(defender["realm_id"]))
	if rank_gap >= 2:
		return 25
	elif rank_gap == 1:
		return 15
	# 好杀性格：基础随机，按 harm_attitude 放大（仍远低于动机/境界差，保留因果感）
	var harm: int = int(attacker.get("harm_attitude", 50))
	if harm >= 60:
		return 5 + (harm - 60) * 15 / 40  # 60→5，100→20
	return 2  # 无动机、同境界、低好杀：摩擦战几乎全放生


func _realm_rank(realm_id: StringName) -> int:
	match realm_id:
		&"realm_zifu": return 4
		&"realm_foundation": return 3
		&"realm_qi_refining": return 2
		_: return 1


## 撤退技能结算（2026-08-09 战斗重构指令5）：
##   撤退不再是全局可选行动，而是装备撤退技能后、低血量触发的战场技能。
##   成功率由技能表 retreat_success_percent 定义（低几率/高几率两档；紫府高档约 50%）。
##   失败：技能已进 CD（通用路径）、继续战斗；成功：失能离场（不处决），且随机位移 3 格（逃遁跑路，指令 2026-08-09）。
func _resolve_retreat_skill(p: Dictionary, skill: Dictionary) -> void:
	var coeff: float = _coeff_of(p, StringName(skill.get("skill_id", "")))
	var success_percent: int = mini(100, roundi(float(skill.get("retreat_success_percent", 30)) * coeff))
	var world_state: Variant = _get_world_state()
	var success := false
	if world_state != null:
		var roll: int = world_state.draw_random_u32(&"combat") % 100
		success = roll < success_percent
	else:
		success = true
	if success:
		p["is_incapacitated"] = true
		combat_log.append({"tick": tick_count, "actor_id": p["runtime_id"], "msg": "%s 施展%s成功，遁出战场" % [p["name"], skill.get("display_name", "遁术")]})
		_relocate_after_retreat(p)
	else:
		combat_log.append({"tick": tick_count, "actor_id": p["runtime_id"], "msg": "%s 施展%s失败，未能脱身" % [p["name"], skill.get("display_name", "遁术")]})


## W17（I6）：玄机类（special）复合技能结算——按技能表实际填充字段路由到既有结算。
## 撤退型（retreat_success_percent>0）走撤退；增益型（buff_type 非空）走增益；伤害型（mult_percent>0）走伤害。
## 这样 special 标签的技能在战斗中不空转，且与 damage/heal/control/buff/retreat 五型共用同一套掌握系数缩放。
func _resolve_special(attacker: Dictionary, target: Dictionary, skill: Dictionary) -> void:
	if int(skill.get("retreat_success_percent", 0)) > 0:
		_resolve_retreat_skill(attacker, skill)
	elif not String(skill.get("buff_type", "")).is_empty():
		_resolve_buff(attacker, target, skill)
	elif int(skill.get("mult_percent", 0)) > 0:
		_resolve_damage(attacker, target, skill)


## 撤退成功后随机位移：在角色当前亚格 3 格半径（切比雪夫距离 ≤3）内随机挑一个**地点**落脚，
## 制造修仙逃遁的"跑路"感（2026-08-09 用户指令）。
##
## 为什么落到地点而不是任意空亚格：人物位置的权威不变量要求 location_runtime_id 始终指向真实地点，
## 且 location.cell_runtime_id == character.cell_runtime_id（见 character_state_collection.validate_references）。
## 只改 subgrid 会让人物"人在别处、索引还挂在原战场"，属半迁移脏状态。
## 因此统一走 world_state.move_character()——它一次性维护地图索引、人物集合地点索引、宏格与亚格坐标。
## 半径内无其他地点时保持原地（撤退本身仍算成功，只是没跑远）。
func _relocate_after_retreat(p: Dictionary) -> void:
	var world_state: Variant = _get_world_state()
	if world_state == null:
		return
	var character: Variant = world_state.characters.get_character(int(p["runtime_id"]))
	if character == null:
		return
	var origin_x: int = int(character.subgrid_x)
	var origin_y: int = int(character.subgrid_y)
	var current_location_runtime_id: int = int(character.location_runtime_id)
	# metric 传非 "manhattan" 即为包围盒口径 = 切比雪夫半径；类型过滤留空表示不限地点类型。
	var no_type_filter: Array[StringName] = []
	var nearby: Array[int] = world_state.map_state.find_location_ids_within_radius(origin_x, origin_y, 3, no_type_filter, "chebyshev")
	var candidates: Array[int] = []
	for location_runtime_id: int in nearby:
		if location_runtime_id != current_location_runtime_id:
			candidates.append(location_runtime_id)
	if candidates.is_empty():
		return
	candidates.sort()  # find_location_ids_within_radius 已排序，此处再兜底一次保证抽样确定性。
	var idx: int = int(world_state.draw_random_u32(&"combat") % candidates.size())
	var target_location_runtime_id: int = candidates[idx]
	if not world_state.move_character(int(p["runtime_id"]), target_location_runtime_id):
		return
	combat_log.append({
		"tick": tick_count,
		"actor_id": p["runtime_id"],
		"msg": "%s 遁至 (%d,%d)" % [p["name"], int(character.subgrid_x), int(character.subgrid_y)],
	})


func _resolve_surrender(p: Dictionary) -> void:
	p["is_incapacitated"] = true
	_maybe_execute(p)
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
			char_state.vital_state.health = maxi(0, char_state.vital_state.health - 20)
			char_state.vital_state.injury_severity = mini(100, char_state.vital_state.injury_severity + 30)
			# 2026-08-12 留活口机制：未被处决（fatal=false）的败者 → 昏迷 1~2 个月（重伤失能而非死亡），
			# 胜者夺走部分物品后放其一条生路；昏迷角色不参与规划，到期苏醒（生命恢复）。
			if not bool(p.get("fatal", false)):
				var unco_days: int = 30 + int(world_state.draw_random_u32(&"combat") % 31) if world_state != null else 45
				char_state.vital_state.unconscious_until_sim_tick = world_state.absolute_sim_tick + unco_days * 1440
			if not winner.is_empty() and int(winner["runtime_id"]) != int(p["runtime_id"]):
				_loot_items(int(winner["runtime_id"]), int(p["runtime_id"]), bool(p.get("fatal", false)))
	combat_log.append({"tick": tick_count, "msg": "战斗结束：%s" % reason})


## 战利品结算（批次7 收口重做）。四条规则：
##   1. 动机优先：为夺某物而战（plunder_target_definition_id），该物必为第一战利品，否则"抢夺动机"名存实亡。
##   2. 统一入口：保管转移一律走 AssetTransferService，自动跳过交易/作业预留物，与交易/商店同语义。
##   3. 生者留产：败而不死者只失去被夺走的部分，其余仍归其所有（原实现让撤退者当场散尽家财，过重且制造满地无主物）。
##      身死者的余物由 CharacterDeathService.drop_owned_items 统一落地，不在此处重复处理。
##   4. 虚拟参与者隔离：挑战 NPC 的 runtime_id 非世界角色，禁止参与流转（原实现会把物品转给不存在的持有者 → 永久黑洞）。
func _loot_items(winner_id: int, loser_id: int, loser_fatal: bool) -> void:
	var world_state: Variant = _get_world_state()
	if world_state == null:
		return
	if winner_id <= 0 or loser_id <= 0:
		return
	if not world_state.characters.has_character(winner_id) or not world_state.characters.has_character(loser_id):
		return
	var priority_ids: Array[int] = []
	var other_ids: Array[int] = []
	for item: Variant in world_state.items.get_items_owned_by(loser_id):
		if item.reserved_trade_runtime_id > 0 or item.reserved_job_runtime_id > 0:
			continue
		if not plunder_target_definition_id.is_empty() and StringName(item.definition_id) == plunder_target_definition_id:
			priority_ids.append(int(item.runtime_id))
		else:
			other_ids.append(int(item.runtime_id))
	var candidate_ids: Array[int] = priority_ids
	candidate_ids.append_array(other_ids)
	var gained: Array[int] = []
	for item_runtime_id: int in candidate_ids:
		if gained.size() >= LOOT_ITEM_COUNT:
			break
		if _transfer_loot(world_state, item_runtime_id, winner_id):
			gained.append(item_runtime_id)
	if gained.is_empty():
		return
	combat_log.append({"tick": tick_count, "msg": "胜利者获得 %d 件物品" % gained.size()})
	loot_results.append({"winner_id": winner_id, "loser_id": loser_id, "gained_ids": gained, "dropped_ids": [] as Array[int]})
	_record_loot_cognition(world_state, winner_id, loser_id, gained)
	# 夺物结仇：败而不死者（及其认得胜者的同门）对胜者结仇，让"抢夺"成为可延续的因果链而非一次性事件。
	if not loser_fatal:
		HATRED_SCRIPT.establish_for_plunder(world_state, loser_id, winner_id)


func _transfer_loot(world_state: Variant, item_runtime_id: int, winner_id: int) -> bool:
	if _assets != null:
		var result: Dictionary = _assets.transfer_custody(world_state, item_runtime_id, &"character", winner_id, &"character", winner_id)
		return bool(result.get("accepted", false))
	# 兜底（未注入资产服务时）：与 AssetTransferService._apply_custody 保持同语义，避免保管字段残留。
	var item: Variant = world_state.items.get_item(item_runtime_id)
	if item == null:
		return false
	item.owner_character_runtime_id = winner_id
	item.location_runtime_id = 0
	item.container_item_runtime_id = 0
	item.claimant_kind = &"character"
	item.claimant_runtime_id = winner_id
	return true


## 战利品的信息流动：交手双方彼此认得对方；胜者知道"从谁手里得了什么"，
## 败者留下"我的东西被谁夺走"的情报——这是后续复仇/索还/悬赏得以涌现的信息种子。
func _record_loot_cognition(world_state: Variant, winner_id: int, loser_id: int, gained: Array[int]) -> void:
	var winner_char: Variant = world_state.characters.get_character(winner_id)
	var loser_char: Variant = world_state.characters.get_character(loser_id)
	if winner_char == null or loser_char == null:
		return
	var first_item_id: int = gained[0]
	if winner_char.decision_state != null and winner_char.decision_state.cognition != null:
		winner_char.decision_state.cognition.add_known_character(loser_id)
		winner_char.decision_state.cognition.add_info_item(
			winner_id, &"intel", loser_id, first_item_id, &"loot_gained", &"high", &"identified",
			"战胜后夺得 %d 件物品" % gained.size(), &"combat_loot",
			world_state.absolute_sim_tick, world_state.allocate_runtime_id())
	if loser_char.life_state == &"alive" and loser_char.decision_state != null and loser_char.decision_state.cognition != null:
		loser_char.decision_state.cognition.add_known_character(winner_id)
		loser_char.decision_state.cognition.add_info_item(
			loser_id, &"intel", winner_id, first_item_id, &"loot_lost", &"high", &"identified",
			"战败被夺走 %d 件物品" % gained.size(), &"combat_loot",
			world_state.absolute_sim_tick, world_state.allocate_runtime_id())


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
