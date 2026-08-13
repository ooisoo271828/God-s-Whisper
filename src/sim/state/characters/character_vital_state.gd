class_name CharacterVitalState
extends RefCounted

var health: int = 100
var injury_severity: int = 0
# Combat attributes (derived from cultivation realm and constitution)
var max_hp: int = 100
var current_hp: int = 100
var attack: int = 10
var defense: int = 10
var speed: int = 10
# 法力（批次7：技能消耗的统一战斗资源）
var max_mana: int = 20
var current_mana: int = 20
# 2026-08-12 战斗留活口机制：昏迷截止 sim tick（0=清醒）。昏迷角色保持 life_state=alive，
# 但不参与规划/行动（由 character_planning_system 检查跳过），到期苏醒（health 部分恢复）。
var unconscious_until_sim_tick: int = 0
var state_version: int = 0


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if health < 0 or health > 100 or injury_severity < 0 or injury_severity > 100:
		errors.append("%s生命或伤势必须在0—100之间。" % context)
	if current_hp < 0 or current_hp > max_hp:
		errors.append("%s当前HP必须在0—最大HP之间。" % context)
	if max_hp <= 0:
		errors.append("%s最大HP必须大于0。" % context)
	if attack < 0 or defense < 0 or speed < 0:
		errors.append("%s战斗属性不得为负。" % context)
	if current_mana < 0 or current_mana > max_mana:
		errors.append("%s当前法力必须在0—最大法力之间。" % context)
	if max_mana <= 0:
		errors.append("%s最大法力必须大于0。" % context)
	if state_version < 0:
		errors.append("%s生命状态版本不得为负。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {"health": health, "injury_severity": injury_severity, "max_hp": max_hp, "current_hp": current_hp, "attack": attack, "defense": defense, "speed": speed, "max_mana": max_mana, "current_mana": current_mana, "unconscious_until_sim_tick": unconscious_until_sim_tick, "state_version": state_version}
