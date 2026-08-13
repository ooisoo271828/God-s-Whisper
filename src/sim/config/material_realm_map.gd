class_name MaterialRealmMap
extends RefCounted

## W3 材料境界化（R3）共享映射：突破丹/界核按境界专属。
## - 小境破关丹（substage_breakthrough，按"当前境界"）：pill_for_realm(当前 realm)
## - 大境晋升核心（realm_breakthrough，按"目标境界=下一阶"）：core_for_next_realm(下一阶 realm)
## 所有校验/掉落/初始发放统一走本映射，避免散落硬编码。

const PILL_BY_REALM := {
	&"realm_fetal_breath": &"item_breakthrough_pill_taixi",
	&"realm_qi_refining": &"item_breakthrough_pill_lianqi",
	&"realm_foundation": &"item_breakthrough_pill_zhuj",
	&"realm_zifu": &"item_breakthrough_pill_zifu",
}

# 键 = 突破"目标境界"（下一阶）；值 = 该境界晋升核心。
const CORE_BY_NEXT_REALM := {
	&"realm_qi_refining": &"item_realm_core_lianqi",
	&"realm_foundation": &"item_realm_core_zhuj",
	&"realm_zifu": &"item_realm_core_zifu",
}

const RANK_BY_REALM := {
	&"realm_fetal_breath": 1,
	&"realm_qi_refining": 2,
	&"realm_foundation": 3,
	&"realm_zifu": 4,
}

const REALM_BY_RANK := {
	1: &"realm_fetal_breath",
	2: &"realm_qi_refining",
	3: &"realm_foundation",
	4: &"realm_zifu",
}


static func pill_for_realm(realm_id: StringName) -> StringName:
	return PILL_BY_REALM.get(realm_id, &"")


static func core_for_next_realm(next_realm_id: StringName) -> StringName:
	return CORE_BY_NEXT_REALM.get(next_realm_id, &"")


static func realm_rank(realm_id: StringName) -> int:
	return int(RANK_BY_REALM.get(realm_id, 0))


static func realm_by_rank(rank: int) -> StringName:
	return REALM_BY_RANK.get(rank, &"")


## 操作者 next_realm（突破到 X）的 realm_id；已达顶（紫府）返回空。
static func next_realm_of(realm_id: StringName) -> StringName:
	var r: int = realm_rank(realm_id)
	if r <= 0 or r >= 4:
		return &""
	return realm_by_rank(r + 1)
