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
# 各源覆盖目标（达到即视为"覆盖充分"；2026-08-11 修底座：见闻/情报目标调低，
# 使 G3 gap 提前收敛——角色积攒 4 条见闻 + 3 条情报已是"消息灵通者"，
# 原 6/4 目标过高导致研习持续 23% 高位垄断）
const G3_KNOWLEDGE_TARGET: int = 4    # 已掌握章节数（对齐阶段书 QUALIFICATION_COUNT=4）
const G3_INFO_TARGET: int = 4         # 见闻 InfoItem 条目数
const G3_INTEL_TARGET: int = 3        # 情报条目数（knowledge_state kind="item" 且 source="intel"）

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
const LIFESPAN_PILL_CONFIG := preload("res://src/sim/config/lifespan_pill_config.gd")
const MATERIAL_REALM_MAP := preload("res://src/sim/config/material_realm_map.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")

# 当前阶段书服务（四把尺拍板①：研习独立 g8 槽需要"当前阶段书掌握数"做精确 gap）。
# 由 catalog 惰性构建；无 catalog（如直接 new() 的测试）时 gap_g8 退化为 0，不影响其他槽。
var _stage_books: RefCounted = null


func _init(catalog: ConfigCatalog = null) -> void:
	if catalog != null:
		_stage_books = STAGE_BOOK_SCRIPT.new(catalog)


# 全部 6 槽 gap（归一化 [0,1]）
func all_gaps(world_state: WorldState, character: Variant) -> Dictionary:
	return {
		"g1": gap_g1(world_state, character),
		"g2": gap_g2(world_state, character),
		"g3": gap_g3(world_state, character),
		"g4": gap_g4(world_state, character),
		"g5": gap_g5(world_state, character),
		"g6": gap_g6(world_state, character),
		"g7": gap_g7_lifespan_extension(world_state, character),
		"g8": gap_g8_study_technique(world_state, character),
	}


# G1 修行：小阶段进度缺口（progress_to_next_realm / 大阶段目标 8000）。
# 注：研习（study_technique）已独立为 g8 槽（四把尺拍板①·第0层治本方案），
# 不再与修炼共享 g1，故 g1 回归纯修为缺口。
func gap_g1(world_state: WorldState, character: Variant) -> float:
	var progress_fraction: float = clampf(float(character.cultivation_state.progress_to_next_realm) / 8000.0, 0.0, 1.0)
	return clampf(1.0 - progress_fraction, 0.0, 1.0)


# G8 研习（四把尺拍板①·第0层治本方案）：独立研习槽，与修炼(g1)解耦。
# gap = 1 − 当前阶段书掌握数 / 所需(4)。用「当前阶段书」(CultivationStageBookService.progress)
# 而非总掌握数，确保多境界突破后每个新阶段都重新产生研习需求（破 P3 错书死循环的根）。
# 取书合法性闸(_has_studyable_technique)已改为只认当前阶段书，故研习只实装当前阶段书，
# gap_g8 与突破门槛(study 满 4 本)口径完全对齐。
func gap_g8_study_technique(world_state: WorldState, character: Variant) -> float:
	if _stage_books == null:
		return 0.0
	var status: Dictionary = _stage_books.progress(character)
	var mastered: int = int(status.get("mastered_count", 0))
	return clampf(1.0 - float(mastered) / float(STAGE_BOOK_QUALIFICATION), 0.0, 1.0)


# G1 突破就绪标志（2026-08-11 修底座第二轮拍板：材料+卷章即可，去仙稻）
# 原口径「材料+卷章+仙稻三齐」导致 30 年 0 人就绪（突破丹/界核掉落本就稀缺，
# 仙稻再作硬约束等于把冲刺加成永远锁死 → 修炼 curve 无 +0.6、修为涨不动 → 突破死锁）。
# 仙稻是生活资源（供给生存），非突破刚需；就绪只问"能不能冲"，不问"日子过不过得下去"。
func breakthrough_ready(world_state: WorldState, character: Variant) -> bool:
	var cult: Variant = character.cultivation_state
	var material_ok := false
	if cult.substage_index >= 3:
		# W3（R3）：大境突破材料=下一境界晋升核心（按操作者境界相对）。
		var next_realm: StringName = MATERIAL_REALM_MAP.next_realm_of(character.realm_definition_id)
		material_ok = _owns_item(world_state, character, MATERIAL_REALM_MAP.core_for_next_realm(next_realm))
	else:
		# W3（R3）：小境突破材料=当前境界破关丹（按操作者境界相对）。
		material_ok = _owns_item(world_state, character, MATERIAL_REALM_MAP.pill_for_realm(character.realm_definition_id))
	# W12：统一口径——"当前阶段池内全章掌握功法数 ≥4"（与 CultivationStageBookService.progress 全章口径一致），
	# 不再用"总掌握章节数 ≥4"（多章书会让总章数虚高、与突破选书语义错位）。
	var books_ok: bool = false
	if _stage_books != null:
		books_ok = int(_stage_books.progress(character).get("mastered_count", 0)) >= STAGE_BOOK_QUALIFICATION
	else:
		books_ok = int(cult.mastered_chapter_ids.size()) >= STAGE_BOOK_QUALIFICATION
	return material_ok and books_ok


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
	# W13：knowledge 分量用统一口径——"当前阶段全章掌握技术数"（与 progress 全章口径一致），
	# 旧实现误用 mastered_chapter_ids.size()（总章节数），多章书会虚高、且非 knowledge 认知语义。
	var knowledge_techniques: int = 0
	if _stage_books != null:
		knowledge_techniques = int(_stage_books.progress(character).get("mastered_count", 0))
	else:
		knowledge_techniques = int(cult.mastered_chapter_ids.size())
	var knowledge_ratio: float = clampf(float(knowledge_techniques) / float(G3_KNOWLEDGE_TARGET), 0.0, 1.0)
	var info_ratio: float = clampf(float(decision.cognition.info_items.size()) / float(G3_INFO_TARGET), 0.0, 1.0)
	var intel_ratio: float = clampf(float(_intel_count(character)) / float(G3_INTEL_TARGET), 0.0, 1.0)
	var gap := (
		G3_WEIGHT_KNOWLEDGE * (1.0 - knowledge_ratio)
		+ G3_WEIGHT_INFORMATION * (1.0 - info_ratio)
		+ G3_WEIGHT_INTEL * (1.0 - intel_ratio)
	)
	return clampf(gap, 0.0, 1.0)


# G4 天地探索：已知地点 vs 探索里程碑（2026-08-11 修底座）
# 分母从全图地点数改为里程碑 24：全图 179 个地点是凡人不可企及的天文数字，
# 原口径 gap 恒≈0.95 → 探索 curve 恒≈0.97 → 探索永不满足、垄断决策（45.7%）。
# 24 ≈ 地图 8×8 宏格的 3 行 × 8 列，是可企及的"探索天地"里程碑；探够即收敛。
const G4_EXPLORE_TARGET: int = 24

func gap_g4(world_state: WorldState, character: Variant) -> float:
	var known: int = character.decision_state.cognition.known_location_runtime_ids.size()
	return clampf(1.0 - float(mini(known, G4_EXPLORE_TARGET)) / float(G4_EXPLORE_TARGET), 0.0, 1.0)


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


# G7 寿元丹延长寿命诉求（aspirational + 紧急）：
# 不持有丹 → 0（由策略合法性闸门直接挡掉候选）；CD 未好 / 已达当前境界加寿上限 → 0（不浪费决策）；
# 临寿终（余量 shortfall≥0.8）→ 1.0（紧急服用，置顶竞争）；
# 其余常驻有价值：持有且有余量即想服用，余量越多越想（买"安全垫"），基线 0.35 避免被永久压死。
func gap_g7_lifespan_extension(world_state: WorldState, character: Variant) -> float:
	if not _owns_lifespan_pill(world_state, character):
		return 0.0
	var cult: Variant = character.cultivation_state
	# last_pill=-1 表示从未服用 → 视为冷却已过，仍可产生需求（首服合法）。
	var since_last_pill: int = world_state.absolute_sim_tick - cult.last_pill_consumed_sim_tick
	if cult.last_pill_consumed_sim_tick >= 0 and since_last_pill < LIFESPAN_PILL_CONFIG.LIFESPAN_PILL_COOLDOWN_SIM_TICKS:
		return 0.0
	var cap: int = LIFESPAN_PILL_CONFIG.cap_sim_ticks(character.realm_definition_id)
	if cult.lifespan_pill_extension_sim_ticks >= cap:
		return 0.0
	if _lifespan_shortfall(character) >= G2_LIFESPAN_SHORTFALL_EMERGENCY:
		return 1.0
	var headroom: float = clampf(float(cap - cult.lifespan_pill_extension_sim_ticks) / float(maxi(cap, 1)), 0.0, 1.0)
	return clampf(0.35 + 0.5 * headroom, 0.0, 1.0)


func _owns_lifespan_pill(world_state: WorldState, character: Variant) -> bool:
	if world_state == null or world_state.items == null:
		return false
	for item: Variant in world_state.items.get_items_owned_by(character.runtime_id):
		if LIFESPAN_PILL_CONFIG.is_lifespan_pill(item.definition_id):
			return true
	return false
