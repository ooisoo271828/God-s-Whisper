class_name CombatDefinitionService
extends RefCounted

## 批次 7：战斗定义服务（catalog 驱动，只读）
## 职责：
##   - 加载技能定义表 combat_skill_definitions（效果/蓝耗/CD/优先级/解锁条件）
##   - 加载境界战斗属性表 realm_combat_attributes（攻防血蓝/回蓝/槽位）
##   - 查询接口：技能定义、境界属性、境界内置技能、功法绑定技能、装备候选排序
## 设计：数值一律从此处读，禁止在战斗实例里硬编码技能表或属性表。

const SKILL_FILE_ID: StringName = &"combat_skill_definitions"
const REALM_ATTR_FILE_ID: StringName = &"realm_combat_attributes"

var _skills: Dictionary = {}      # skill_id(StringName) -> Dictionary（原始行 + 派生）
var _realm_attrs: Dictionary = {} # realm_id(StringName) -> Dictionary
var _technique_all_chapters: Dictionary = {}  # technique_id(StringName) -> Array[chapter_id]
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	if catalog == null:
		_errors.append("战斗定义服务缺少配置目录。")
		return
	for row: Dictionary in catalog.get_csv_rows(SKILL_FILE_ID):
		var skill_id := StringName(row["skill_id"])
		_skills[skill_id] = {
			"skill_id": skill_id,
			"display_name": String(row.get("display_name", "")),
			"skill_kind": StringName(row.get("skill_kind", "active")),
			"effect_type": StringName(row.get("effect_type", "damage")),
			"mana_cost": int(row.get("mana_cost", 0)),
			"cooldown_ticks": int(row.get("cooldown_ticks", 0)),
			"priority": int(row.get("priority", 0)),
			"mult_percent": int(row.get("mult_percent", 0)),
			"control_ticks": int(row.get("control_ticks", 0)),
			"buff_type": StringName(row.get("buff_type", "")),
			"buff_amount": int(row.get("buff_amount", 0)),
			"buff_ticks": int(row.get("buff_ticks", 0)),
			"unlock_realm_id": StringName(row.get("unlock_realm_id", "")),
			"source_technique_id": StringName(row.get("source_technique_id", "")),
			"retreat_success_percent": int(row.get("retreat_success_percent", 0)),
		}
	for row: Dictionary in catalog.get_csv_rows(REALM_ATTR_FILE_ID):
		var realm_id := StringName(row["realm_id"])
		_realm_attrs[realm_id] = {
			"max_hp": int(row.get("max_hp", 60)),
			"attack": int(row.get("attack", 8)),
			"defense": int(row.get("defense", 6)),
			"speed": int(row.get("speed", 10)),
			"max_mana": int(row.get("max_mana", 20)),
			"mana_regen_per_tick": int(row.get("mana_regen_per_tick", 1)),
			"skill_slot_count": int(row.get("skill_slot_count", 2)),
		}
	# W4（A1/A4/I7）：加载章节→功法映射，供掌握进度系数计算（按 source_technique_id 反查总章节数）。
	for row: Dictionary in catalog.get_csv_rows(&"technique_chapters"):
		var tid: StringName = StringName(row["technique_id"])
		if not _technique_all_chapters.has(tid):
			_technique_all_chapters[tid] = []
		_technique_all_chapters[tid].append(StringName(row["chapter_id"]))
	if _skills.is_empty():
		_errors.append("战斗技能定义表为空。")
	if _realm_attrs.is_empty():
		_errors.append("境界战斗属性表为空。")


func get_errors() -> Array[String]:
	return _errors.duplicate()


func has_skill(skill_id: StringName) -> bool:
	return _skills.has(skill_id)


func get_skill(skill_id: StringName) -> Dictionary:
	return _skills.get(skill_id, {})


func get_realm_attrs(realm_id: StringName) -> Dictionary:
	return _realm_attrs.get(realm_id, {})


## 境界内置技能（unlock_realm_id == realm_id），按 priority 降序。
func realm_skills(realm_id: StringName) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for skill: Dictionary in _skills.values():
		if StringName(skill["unlock_realm_id"]) == realm_id:
			result.append(skill)
	_sort_by_priority_desc(result)
	return result


## 功法绑定技能（source_technique_id == technique_id），按 priority 降序。
func technique_skills(technique_id: StringName) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for skill: Dictionary in _skills.values():
		if StringName(skill["source_technique_id"]) == technique_id:
			result.append(skill)
	_sort_by_priority_desc(result)
	return result


## 装备候选：境界内置技能 + 已掌握功法绑定技能，按 priority 降序。
## mastered_technique_ids：已掌握（整部）功法集合。
func equipment_candidates(realm_id: StringName, mastered_technique_ids: Array) -> Array[StringName]:
	var candidates: Array[Dictionary] = []
	for skill: Dictionary in _skills.values():
		var is_realm: bool = StringName(skill["unlock_realm_id"]) == realm_id
		var technique_id: StringName = StringName(skill["source_technique_id"])
		var is_technique: bool = not technique_id.is_empty() and mastered_technique_ids.has(technique_id)
		if is_realm or is_technique:
			candidates.append(skill)
	_sort_by_priority_desc(candidates)
	var result: Array[StringName] = []
	for skill: Dictionary in candidates:
		result.append(StringName(skill["skill_id"]))
	return result


## 角色在战斗中的基础属性快照（攻防血蓝速度 + 回蓝），按境界从表读。
func base_attributes(realm_id: StringName) -> Dictionary:
	var attrs: Dictionary = get_realm_attrs(realm_id)
	if attrs.is_empty():
		attrs = get_realm_attrs(&"realm_fetal_breath")
	return {
		"max_hp": int(attrs.get("max_hp", 60)),
		"attack": int(attrs.get("attack", 8)),
		"defense": int(attrs.get("defense", 6)),
		"speed": int(attrs.get("speed", 10)),
		"max_mana": int(attrs.get("max_mana", 20)),
		"mana_regen_per_tick": int(attrs.get("mana_regen_per_tick", 1)),
	}


func slot_limit_for(realm_id: StringName) -> int:
	return int(get_realm_attrs(realm_id).get("skill_slot_count", 2))


## W4（A1/A4/C1/I7）：功法绑定技能效果「掌握进度系数」。
## 解锁与效果分离——技能一旦掌握 ≥1 章即解锁装备（unlock_skill），但效果按掌握章数缩放：
##   ≥1 章 → 0.6 保底；满章 → 1.0；中间按 (掌握章数 / 总章数) 线性插值 [0.6, 1.0]。
## 通用技能（source_technique_id 为空，境界内置/基础掌击）→ 系数恒 1.0（满效，I7）。
## 生效字段（I7）：mult_percent / buff_amount / control_ticks / retreat_success_percent 全部随章递增；
## 不参与：mana_cost / cooldown_ticks / priority。
func mastery_coefficient(character: Variant, skill_id: StringName) -> float:
	var skill: Dictionary = _skills.get(skill_id, {})
	var source: StringName = StringName(skill.get("source_technique_id", ""))
	if source.is_empty():
		return 1.0
	var total: int = int(_technique_all_chapters.get(source, []).size())
	if total == 0:
		return 1.0
	var mastered_set: Dictionary = {}
	for ch: StringName in character.cultivation_state.mastered_chapter_ids:
		mastered_set[ch] = true
	var mastered: int = 0
	for ch: StringName in _technique_all_chapters.get(source, []):
		if mastered_set.has(ch):
			mastered += 1
	if mastered <= 0:
		return 1.0
	var coeff: float = 0.6 + 0.4 * (float(mastered) / float(total))
	return clampf(coeff, 0.6, 1.0)


func _sort_by_priority_desc(values: Array[Dictionary]) -> void:
	values.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ap: int = int(a.get("priority", 0))
		var bp: int = int(b.get("priority", 0))
		if ap != bp:
			return ap > bp
		return String(a.get("skill_id", "")) < String(b.get("skill_id", ""))
	)
