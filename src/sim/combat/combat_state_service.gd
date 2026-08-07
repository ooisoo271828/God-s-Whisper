class_name CombatStateService
extends RefCounted

## 批次 7：角色战斗状态服务（解锁/装备/属性刷新）
## 职责：
##   - 建局/突破/研读三处统一调用：按境界解锁内置技能、按已掌握功法解锁绑定技能、
##     槽位扩容、vital 战斗属性（攻防血蓝速）随境界刷新
## 依赖：CombatDefinitionService（catalog 驱动，只读）

const CHAPTER_FILE_ID: StringName = &"technique_chapters"
const COMBAT_DEFINITION_SCRIPT := preload("res://src/sim/combat/combat_definition_service.gd")

var _definitions: RefCounted  # CombatDefinitionService
var _technique_by_chapter: Dictionary = {}  # chapter_id -> technique_id
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	_definitions = COMBAT_DEFINITION_SCRIPT.new(catalog)
	_errors.append_array(_definitions.get_errors())
	if catalog == null:
		_errors.append("战斗状态服务缺少配置目录。")
		return
	for row: Dictionary in catalog.get_csv_rows(CHAPTER_FILE_ID):
		_technique_by_chapter[StringName(row["chapter_id"])] = StringName(row["technique_id"])


func get_errors() -> Array[String]:
	return _errors.duplicate()


func get_definitions() -> RefCounted:
	return _definitions


## 建局/突破后调用：按当前境界刷新战斗属性 + 解锁 + 重装备。
func refresh_for_realm(character: Variant) -> void:
	if character == null:
		return
	var realm_id: StringName = character.realm_definition_id
	var attrs: Dictionary = _definitions.base_attributes(realm_id)
	character.vital_state.max_hp = int(attrs["max_hp"])
	character.vital_state.current_hp = mini(character.vital_state.current_hp, int(attrs["max_hp"]))
	character.vital_state.attack = int(attrs["attack"])
	character.vital_state.defense = int(attrs["defense"])
	character.vital_state.speed = int(attrs["speed"])
	character.vital_state.max_mana = int(attrs["max_mana"])
	character.vital_state.current_mana = mini(character.vital_state.current_mana, int(attrs["max_mana"]))
	character.vital_state.state_version += 1
	# 解锁：境界内置技能
	for skill: Dictionary in _definitions.realm_skills(realm_id):
		character.combat_state.unlock_skill(StringName(skill["skill_id"]))
	# 解锁：已掌握功法绑定技能
	for technique_id: StringName in _mastered_technique_ids(character):
		for skill: Dictionary in _definitions.technique_skills(technique_id):
			character.combat_state.unlock_skill(StringName(skill["skill_id"]))
	# 重装备（按 priority 取前 N，N=槽位上限）
	var candidates: Array[StringName] = _definitions.equipment_candidates(realm_id, _mastered_technique_ids(character))
	character.combat_state.reconfigure_slots(candidates, _definitions.slot_limit_for(realm_id))


## 研读掌握章节后调用：若该功法有绑定技能则解锁并重装备。
func on_technique_chapter_mastered(character: Variant, chapter_id: StringName) -> void:
	if character == null:
		return
	var technique_id: StringName = _technique_by_chapter.get(chapter_id, &"")
	if technique_id.is_empty():
		return
	var changed := false
	for skill: Dictionary in _definitions.technique_skills(technique_id):
		if character.combat_state.unlock_skill(StringName(skill["skill_id"])):
			changed = true
	if changed:
		var candidates: Array[StringName] = _definitions.equipment_candidates(character.realm_definition_id, _mastered_technique_ids(character))
		character.combat_state.reconfigure_slots(candidates, _definitions.slot_limit_for(character.realm_definition_id))


func _mastered_technique_ids(character: Variant) -> Array[StringName]:
	var result: Array[StringName] = []
	var seen: Dictionary = {}
	for chapter_id: StringName in character.cultivation_state.mastered_chapter_ids:
		var technique_id: StringName = _technique_by_chapter.get(chapter_id, &"")
		if technique_id.is_empty() or seen.has(String(technique_id)):
			continue
		seen[String(technique_id)] = true
		result.append(technique_id)
	result.sort()
	return result
