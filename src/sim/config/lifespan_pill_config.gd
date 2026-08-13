class_name LifespanPillConfig
extends RefCounted

# =============================================================
# 寿元丹（消耗性加寿道具）全局配置 —— 单一权威源
# 凡是"丹药加多少年 / 加寿上限 / 服用 CD"的口径都从这里读，
# 杜绝 cultivation_progression_service 与 slot_gap_evaluator 各抄一份导致漂移。
# 数值来源：2026-08-11 用户拍板（CD=3 个月；4 层 0.5/1/2/3 年）+ 设计确认
# （加寿上限 = 当前境界寿命均值 × LIFESPAN_PILL_CAP_FRACTION）。
# 境界寿命均值与 world_bootstrap_service._initial_lifespan_ticks 保持一致
# （胎息55/练气75/筑基105/紫府160 年，演化加速压缩后的现行值）。
# =============================================================

const DAY_TICKS: int = 1440

# 加寿上限占"当前境界寿命均值"的比例（用户拍板 30%）
const LIFESPAN_PILL_CAP_FRACTION: float = 0.30

# 服用 CD：两次服用之间的最小间隔（用户拍板 3 个月）
const LIFESPAN_PILL_COOLDOWN_SIM_TICKS: int = 3 * 30 * DAY_TICKS

# 各境界寿命均值（年），与 world_bootstrap_service 同步
const REALM_LIFESPAN_MEAN_YEARS: Dictionary = {
	&"realm_fetal_breath": 55,
	&"realm_qi_refining": 75,
	&"realm_foundation": 105,
	&"realm_zifu": 160,
}

# 4 层寿元丹各加寿年数（用户拍板：凡寿0.5/灵寿1/玄寿2/仙寿3）
const LIFESPAN_PILL_YEARS: Dictionary = {
	&"item_lifespan_pill_ward": 0.5,
	&"item_lifespan_pill_spirit": 1.0,
	&"item_lifespan_pill_mystic": 2.0,
	&"item_lifespan_pill_immortal": 3.0,
}

# 高→低价值顺序（调度时优先服用高价值丹）
const PILL_TIER_ORDER: Array[StringName] = [
	&"item_lifespan_pill_immortal",
	&"item_lifespan_pill_mystic",
	&"item_lifespan_pill_spirit",
	&"item_lifespan_pill_ward",
]


static func is_lifespan_pill(definition_id: StringName) -> bool:
	return LIFESPAN_PILL_YEARS.has(definition_id)


static func years_for(definition_id: StringName) -> float:
	return float(LIFESPAN_PILL_YEARS.get(definition_id, 0.0))


# 当前境界加寿上限（tick）：均值 × 30% × 365 × 1440
static func cap_sim_ticks(realm_id: StringName) -> int:
	var mean_years: int = int(REALM_LIFESPAN_MEAN_YEARS.get(realm_id, 60))
	return int(float(mean_years) * LIFESPAN_PILL_CAP_FRACTION * 365.0 * float(DAY_TICKS))
