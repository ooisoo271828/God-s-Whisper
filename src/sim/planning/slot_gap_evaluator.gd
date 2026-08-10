class_name SlotGapEvaluator
extends RefCounted

# =============================================================
# 6 需求槽 gap 求值器（Pkg-0 评分内核共享依赖）
# 口径来源：行为决策系统重构总方案 §3.5（gap 语义）+ §6.2（曲线）
#          + 2026-08-10 Lord Cypher 拍板数值（G3 a/b/c=0.4/0.3/0.3、
#          G6 5/30/0.5:0.3:0.2、G1 就绪=材料+卷章+资源全齐、
#          G2 寿命线=剩余≤20%）。
# 评分器（strategy_domain_scorer）与每月自省扫描（character_planning_system）
# 共用本求值器，保证"议题生成判据"与"候选评分判据"同一口径。
# =============================================================

# —— G3 认知获取 gap 归一化系数（知识/信息/情报，已拍板 0.4/0.3/0.3）——
const G3_WEIGHT_KNOWLEDGE: float = 0.4
const G3_WEIGHT_INFORMATION: float = 0.3
const G3_WEIGHT_INTEL: float = 0.3
# 各源覆盖目标（达到即视为"覆盖充分"，可调参数）
const G3_KNOWLEDGE_TARGET: int = 4    # 已掌握章节数（对齐阶段书 QUALIFICATION_COUNT=4）
const G3_INFO_TARGET: int = 6         # 见闻 InfoItem 条目数
const G3_INTEL_TARGET: int = 4        # 情报条目数（knowledge_state kind="item" 且 source="intel"）

# —— G6 关系网络 gap 归一化系数（已拍板 5 / 30 / 0.5:0.3:0.2）——
const G6_WEIGHT_SPARSE: float = 0.5
const G6_WEIGHT_TRUST: float = 0.3
const G6_WEIGHT_RECENCY: float = 0.2
const G6_TARGET_REL_COUNT: int = 5
const G6_TRUST_FLOOR: int = 30
const G6_RECENCY_MONTHS: float = 24.0  # 久未社交超过 24 月 → recency 封顶 1.0

# —— G2 硬地板阈值（已拍板：伤势 severity≥0.4 或 寿命余量 shortfall≥0.8=剩余≤20%）——
const G2_INJURY_EMERGENCY: float = 0.4
const G2_LIFESPAN_SHORTFALL_EMERGENCY: float = 0.8

# —— G1 突破就绪（已拍板：材料+卷章+资源全齐 → readiness=1）——
const STAGE_BOOK_QUALIFICATION: int = 4  # 对齐 cultivation_stage_book_service.QUALIFICATION_COUNT

# —— 每月自省扫描议题生成阈值（gap ≥ 阈值 → 生成对应议题）——
const INTROSPECTION_GAP_THRESHOLD: float = 0.5

# —— G5 组织发展 gap 基线（可调参数；散修低、成员高）——
const G5_ROGUE_BASE_GAP: float = 0.15
const G5_MEMBER_BASE_GAP: float = 0.3
const G5_ISSUE_PRESSURE_NORM: int = 3  # 3 个活跃议题视为满压力

const MINUTES_PER_MONTH: int = 30 * 1440
const LIFESPAN_CAP_TICKS: int = 500 * 365 * 1440  # 与 character_planning_system._lifespan_cap 一致


# 全部 6 槽 gap（归一化 [0,1]）
func all_gaps(world_state: WorldState, character: Variant) -> Dictionary:
	return {
		"g1": gap_g1(world_state, character),
		"g2": gap_g2(world_state, character),
		"g3": gap_g3(world_state, character),
		"g4": gap_g4(world_state, character),
		"g5": gap_g5(world_state, character),
		"g6": gap_g6(world_state, character),
	}


# G1 修行：小阶段进度缺口（progress_to_next_realm / 大阶段目标 8000）
func gap_g1(world_state: WorldState, character: Variant) -> float:
	var progress_fraction: float = clampf(float(character.cultivation_state.progress_to_next_realm) / 8000.0, 0.0, 1.0)
	return clampf(1.0 - progress_fraction, 0.0, 1.0)


# G1 突破就绪标志（已拍板：材料+卷章+资源全齐 → true）
func breakthrough_ready(world_state: WorldState, character: Variant) -> bool:
	var cult: Variant = character.cultivation_state
	var material_ok := false
	if cult.substage_index >= 3:
		material_ok = _owns_item(world_state, character, &"item_realm_core")
	else:
		material_ok = _owns_item(world_state, character, &"item_breakthrough_pill")
	var books_ok: bool = int(cult.mastered_chapter_ids.size()) >= STAGE_BOOK_QUALIFICATION
	var rice_ok: bool = int(cult.immortal_rice_units) >= int(character.livelihood_state.target_resource_units)
	return material_ok and books_ok and rice_ok


# G2 安稳（硬地板）：伤势与寿命缺口的较大者
func gap_g2(world_state: WorldState, character: Variant) -> float:
	var injury_norm: float = clampf(float(character.vital_state.injury_severity) / 100.0, 0.0, 1.0)
	var lifespan_shortfall := 0.0
	var remaining: int = int(character.cultivation_state.remaining_lifespan_sim_ticks)
	if remaining > 0:
		lifespan_shortfall = clampf(1.0 - float(remaining) / float(LIFESPAN_CAP_TICKS), 0.0, 1.0)
	else:
		lifespan_shortfall = 1.0
	return maxf(injury_norm, lifespan_shortfall)


# G2 硬地板触发判定（伤势 ≥0.4 或 寿命余量 shortfall ≥0.8 → EMERGENCY 置顶）
func is_g2_emergency(world_state: WorldState, character: Variant) -> bool:
	return (
		float(character.vital_state.injury_severity) / 100.0 >= G2_INJURY_EMERGENCY
		or _lifespan_shortfall(character) >= G2_LIFESPAN_SHORTFALL_EMERGENCY
	)


# G3 认知获取：知识/信息/情报三源缺口加权（a/b/c 已拍板 0.4/0.3/0.3）
func gap_g3(world_state: WorldState, character: Variant) -> float:
	var cult: Variant = character.cultivation_state
	var decision: Variant = character.decision_state
	var knowledge_ratio: float = clampf(float(cult.mastered_chapter_ids.size()) / float(G3_KNOWLEDGE_TARGET), 0.0, 1.0)
	var info_ratio: float = clampf(float(decision.cognition.info_items.size()) / float(G3_INFO_TARGET), 0.0, 1.0)
	var intel_ratio: float = clampf(float(_intel_count(character)) / float(G3_INTEL_TARGET), 0.0, 1.0)
	var gap := (
		G3_WEIGHT_KNOWLEDGE * (1.0 - knowledge_ratio)
		+ G3_WEIGHT_INFORMATION * (1.0 - info_ratio)
		+ G3_WEIGHT_INTEL * (1.0 - intel_ratio)
	)
	return clampf(gap, 0.0, 1.0)


# G4 天地探索：已知地点占比缺口
func gap_g4(world_state: WorldState, character: Variant) -> float:
	var total: int = world_state.map_state.get_location_count()
	if total <= 0:
		return 0.0
	var known: int = character.decision_state.cognition.known_location_runtime_ids.size()
	return clampf(1.0 - float(known) / float(total), 0.0, 1.0)


# G5 组织发展：议题压力 + 组织成长基线（散修低基、成员高基）
func gap_g5(world_state: WorldState, character: Variant) -> float:
	if character.organization_runtime_id <= 0:
		return G5_ROGUE_BASE_GAP
	var organization: Variant = world_state.organizations.get_organization(character.organization_runtime_id)
	if organization == null:
		return G5_ROGUE_BASE_GAP
	var active := 0
	for issue: Variant in organization.issues:
		if issue.is_active():
			active += 1
	var pressure: float = clampf(float(active) / float(G5_ISSUE_PRESSURE_NORM), 0.0, 1.0)
	return clampf(0.5 * pressure + G5_MEMBER_BASE_GAP, 0.0, 1.0)


# G6 关系网络：稀疏/信任缺口/久未社交 加权（a/b/c 已拍板 0.5/0.3/0.2）
func gap_g6(world_state: WorldState, character: Variant) -> float:
	var decision: Variant = character.decision_state
	var count := 0
	var trust_sum := 0
	for relationship: Variant in decision.relationships:
		if relationship.target_kind == &"character":
			count += 1
			trust_sum += int(relationship.trust)
	var sparse: float = clampf(float(G6_TARGET_REL_COUNT - count) / float(G6_TARGET_REL_COUNT), 0.0, 1.0)
	var mean_trust := 0.0
	if count > 0:
		mean_trust = float(trust_sum) / float(count)
	var trust_gap: float = 1.0 - mean_trust / 100.0
	var recency := 1.0
	var last_social_tick: int = _last_social_tick(character)
	if last_social_tick > 0:
		var months: float = float(world_state.absolute_sim_tick - last_social_tick) / float(MINUTES_PER_MONTH)
		recency = clampf(months / G6_RECENCY_MONTHS, 0.0, 1.0)
	var gap := G6_WEIGHT_SPARSE * sparse + G6_WEIGHT_TRUST * trust_gap + G6_WEIGHT_RECENCY * recency
	return clampf(gap, 0.0, 1.0)


func _intel_count(character: Variant) -> int:
	var result := 0
	for key: Variant in character.knowledge_state.entries:
		var entry: Dictionary = character.knowledge_state.entries[key]
		if String(entry.get("kind", "")) == "item" and String(entry.get("source", "")) == "intel":
			result += 1
	return result


func _last_social_tick(character: Variant) -> int:
	var best := 0
	for job: Variant in character.decision_state.jobs:
		if job.job_type == &"socialize":
			best = maxi(best, int(job.created_sim_tick))
	return best


func _lifespan_shortfall(character: Variant) -> float:
	var remaining: int = int(character.cultivation_state.remaining_lifespan_sim_ticks)
	if remaining <= 0:
		return 1.0
	return clampf(1.0 - float(remaining) / float(LIFESPAN_CAP_TICKS), 0.0, 1.0)


func _owns_item(world_state: WorldState, character: Variant, definition_id: StringName) -> bool:
	if world_state == null or world_state.items == null:
		return false
	for item: Variant in world_state.items.get_items_owned_by(character.runtime_id):
		if item.definition_id == definition_id:
			return true
	return false
