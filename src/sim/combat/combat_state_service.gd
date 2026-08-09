class_name CombatStateService
extends RefCounted

const DETERMINISTIC_SORT := preload("res://src/sim/ordering/deterministic_sort.gd")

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
	# 重装备（突破后全量刷新：境界变了，技能体系整体换血）
	var candidates: Array[StringName] = _definitions.equipment_candidates(realm_id, _mastered_technique_ids(character))
	character.combat_state.reconfigure_slots(candidates, _definitions.slot_limit_for(realm_id))


## 研读掌握章节后调用：若该功法有绑定技能则解锁并重装备。
## 2026-08-09 战斗重构指令4：获得新技能后刺激技能栏调整——保留约一半旧技能、纳入新技能，
## 而非全量重装，让技能组合随时间演化。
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
		# 获得新技能 → 保留一半旧技能（确定性选取：取旧装备的前半，新技能 priority 高自然补齐）
		var old_equipped: Array[StringName] = character.combat_state.equipped_skill_ids.duplicate()
		var keep_half: Array[StringName] = []
		for i: int in range(int(old_equipped.size() / 2)):
			keep_half.append(old_equipped[i])
		character.combat_state.reconfigure_slots(candidates, _definitions.slot_limit_for(character.realm_definition_id), keep_half)


func _mastered_technique_ids(character: Variant) -> Array[StringName]:
	var result: Array[StringName] = []
	var seen: Dictionary = {}
	for chapter_id: StringName in character.cultivation_state.mastered_chapter_ids:
		var technique_id: StringName = _technique_by_chapter.get(chapter_id, &"")
		if technique_id.is_empty() or seen.has(String(technique_id)):
			continue
		seen[String(technique_id)] = true
		result.append(technique_id)
	# StringName 默认排序比的是驻留指针地址，会随进程历史漂移；必须按字典序。
	DETERMINISTIC_SORT.string_names_in_place(result)
	return result


## 周期性技能栏调整（2026-08-09 战斗重构指令4）：修行单位时常调整技能组合，不一辈子不变。
## 由月度流水线低频调用（每半年），用 combat 随机流决定本次是否调整 + 保留哪些旧技能。
func maybe_rotate_loadout(character: Variant, world_state: Variant) -> void:
	if character == null or character.combat_state == null or world_state == null:
		return
	# 约 40% 概率触发一次调整（半年一次 → 平均每 15 个月调一次，合理节奏）
	var trigger: int = int(world_state.draw_random_u32(&"combat") % 100)
	if trigger >= 40:
		return
	# 随机决定保留哪些旧技能：从旧装备中等概率抽取一部分（0~70% 保留）
	var old_equipped: Array[StringName] = character.combat_state.equipped_skill_ids.duplicate()
	var keep_ids: Array[StringName] = []
	for skill_id: StringName in old_equipped:
		var keep_roll: int = int(world_state.draw_random_u32(&"combat") % 100)
		if keep_roll < 60:
			keep_ids.append(skill_id)
	var candidates: Array[StringName] = _definitions.equipment_candidates(character.realm_definition_id, _mastered_technique_ids(character))
	character.combat_state.reconfigure_slots(candidates, _definitions.slot_limit_for(character.realm_definition_id), keep_ids)
