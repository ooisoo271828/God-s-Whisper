class_name CharacterCombatState
extends RefCounted

const DETERMINISTIC_SORT := preload("res://src/sim/ordering/deterministic_sort.gd")

## 批次 7：角色战斗状态（技能解锁集 + 装备槽）
## 设计：装备格不分主动/被动，只有一个槽位上限（境界越高槽位越多，用户确认）；
##       槽位内装什么由 AI 自动装配（按技能 priority 取已解锁的前 N 个），手动配装留玩家循环。
## 解锁来源：
##   1. 境界内置技能（unlock_realm_id 非空，realm_combat_attributes/builtin）——大境界突破时解锁；
##   2. 功法绑定技能（source_technique_id 非空）——研读掌握该功法时解锁。
## 只保存 skill 定义 ID（稳定小写），不复制技能数值；数值一律从配置表读。

var unlocked_skill_ids: Array[StringName] = []
var equipped_skill_ids: Array[StringName] = []
var skill_slot_limit: int = 2
var version: int = 0


func unlock_skill(skill_id: StringName) -> bool:
	if skill_id.is_empty():
		return false
	if unlocked_skill_ids.has(skill_id):
		return false
	unlocked_skill_ids.append(skill_id)
	# 必须用字典序排序：Godot 对 StringName 的 `<` 比的是驻留指针地址，
	# 直接 .sort() 会让顺序随进程历史漂移，破坏存读档等价性。
	DETERMINISTIC_SORT.string_names_in_place(unlocked_skill_ids)
	version += 1
	return true


func is_unlocked(skill_id: StringName) -> bool:
	return unlocked_skill_ids.has(skill_id)


## 自动装配：按给定已排序的候选（priority 降序）重新装备到槽位上限。
## 传入的 candidates 必须已按优先装配顺序排好（由调用方从配置表按 priority 降序生成）。
## 2026-08-09 战斗重构指令4：技能栏动态调整——调用方传入 keep_ids（本次要保留的旧技能集合，
## 由调用方用随机流决定保留哪些），其余槽位从候选（新技能 priority 高）补齐，实现技能组合演化。
func reconfigure_slots(candidates: Array[StringName], limit: int, keep_ids: Array[StringName] = []) -> void:
	var new_limit: int = maxi(1, limit)
	var changed: bool = new_limit != skill_slot_limit
	skill_slot_limit = new_limit
	var equipped: Array[StringName] = []
	# 保留调用方指定的旧技能（必须在已解锁集合内）
	for skill_id: StringName in keep_ids:
		if equipped.size() >= skill_slot_limit:
			break
		if not unlocked_skill_ids.has(skill_id) or equipped.has(skill_id):
			continue
		equipped.append(skill_id)
	# 补齐：从候选（新优先）中取未装备的，直至槽位满
	for candidate: StringName in candidates:
		if equipped.size() >= skill_slot_limit:
			break
		if equipped.has(candidate) or not unlocked_skill_ids.has(candidate):
			continue
		equipped.append(candidate)
	DETERMINISTIC_SORT.string_names_in_place(equipped)
	if equipped != equipped_skill_ids:
		changed = true
	equipped_skill_ids = equipped
	if changed:
		version += 1


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if skill_slot_limit < 1:
		errors.append("%s技能槽位上限必须大于0。" % context)
	if equipped_skill_ids.size() > skill_slot_limit:
		errors.append("%s装备技能数超过槽位上限。" % context)
	var seen: Dictionary = {}
	for skill_id: StringName in equipped_skill_ids:
		if seen.has(String(skill_id)):
			errors.append("%s装备技能重复：%s。" % [context, String(skill_id)])
		seen[String(skill_id)] = true
		if not unlocked_skill_ids.has(skill_id):
			errors.append("%s装备了未解锁技能：%s。" % [context, String(skill_id)])
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"unlocked_skill_ids": _string_array(unlocked_skill_ids),
		"equipped_skill_ids": _string_array(equipped_skill_ids),
		"skill_slot_limit": skill_slot_limit,
		"version": version,
	}


static func _string_array(values: Array[StringName]) -> Array[String]:
	var result: Array[String] = []
	for value: StringName in values:
		result.append(String(value))
	return result
