class_name StrategyDomainScorer
extends RefCounted

# =============================================================
# 行为决策评分内核（Pkg-0 重写，2026-08-10 拍板）
# 旧模型：base_score 手填绝对值 + 全部加性补丁（continuity/issue_relevance/
#         resource_need/growth_ladder/satiation/social_frustration）——已废。
# 新模型（行为决策总方案 §6）：
#   score(candidate) = W_need(slot,P) × curve_slot(gap_slot) × 人格域调制(c,P) + 正交惩罚
#   - slot(c)    ：候选经 route B（bottleneck_id→槽 / goal_category→槽 / step_kind→槽）
#                  落到唯一主槽，不再依赖外部 selected_issue（根治评分解耦）。
#   - gap_slot   ：SlotGapEvaluator 统一口径（与每月自省扫描共享）。
#   - W_need     ：轴线基础权重 [0.2,3.0] × 人格乘子 [0.4,2.5]（§6.3 矩阵）。
#   - curve_slot ：每槽效用曲线（§6.2：G1 指数+就绪 / G2 硬地板 / G3 饱和 /
#                  G4·G5 轻饱和 / G6 线性）。
#   - 人格域调制 ：§6.1 公式项。单槽主导下同槽候选 gap/W/curve 全同，
#                 若无此项则 sort_order 一锤定音、槽内塌缩为单一策略
#                 （实测 24 月全员采资源、修炼 0 入选、世界停滞）。
#                 故用候选自身人格亲和列（risk/ambition/time/promise/suspicion _weight，
#                 旧 CSV 列复用）做槽内乘性调制 [0.5,1.5]，让人格决定"同槽内选哪条"，
#                 同时不削弱槽间分化（W_need 仍是主驱动）。
#   - 正交惩罚   ：satiation / social_frustration 为选择层临时 modifier，
#                  不进 need_score（§6.4）。
#   - G2 硬地板  ：伤势≥0.4 或 寿命余量 shortfall≥0.8 → 分数置顶 EMERGENCY=1000。
# A/B 开关：GW_AB_LEGACY_SCORER=1 回退旧纯加法 scorer（对照用，T2 通过后移除）。
# =============================================================

const SLOT_GAP_EVALUATOR_SCRIPT := preload("res://src/sim/planning/slot_gap_evaluator.gd")

const EMERGENCY_SCORE: int = 1000

# W7：评分基数重标定——need×curve 放大 ×10，让真实需求差主导排名（消除 0-3 分噪声竞争）。
# 正交惩罚同步放大 ×10（12→120 / -200→-2000），保持"相对量"语义、避免被新量纲淹没。
const SATIATION_PENALTY_PER_ACTION: int = 120
const SATIATION_HARD_PENALTY: int = -2000

var _gap_evaluator: RefCounted

# 行为重复厌倦的数值差异：不同行为类型有不同厌倦节奏。
# [start_after, hard_limit]：连续 start_after 次后开始渐进厌倦，hard_limit 次后强制换向。
# W9 satiation 按行为性质分级（F2-3）：
#  知识学习类（study/write）宽 [4,5]（连续研习凑齐多章不被过早踢断）；
#  劳动/重复类（gather/move）维持 [2,3]；修炼类（cultivate）适度 [3,4]；其余不变。
const SATIATION_BY_JOB_TYPE: Dictionary = {
	&"cultivate": [3, 4],
	&"study_technique": [4, 5],
	&"gather_resource": [2, 3],
	&"recover": [3, 4],
	&"socialize": [2, 3],
	&"move": [2, 3],
	&"information": [2, 3],
	&"routine": [2, 3],
	&"use_lifespan_pill": [1, 2],
	&"write_technique": [4, 5],
}
const DEFAULT_SATIATION: Array[int] = [2, 3]

# —— route B 映射表（bottleneck_id → 槽；来源：行为决策总方案 §4.3 / §5 ③）——
# 注意：bottleneck_stability_risk 的两个候选（seek_resource_site/build_reserve）
# 均为资源获取行为，仙稻=修炼资源 → 归 G1（§4.4-2 订正），不落 G2。
const BOTTLENECK_TO_SLOT: Dictionary = {
	&"bottleneck_injury": &"g2",
	&"bottleneck_cultivation_progress": &"g1",
	&"bottleneck_technique_learning": &"g8",
	&"bottleneck_breakthrough_material": &"g1",
	&"bottleneck_breakthrough_ready": &"g1",
	&"bottleneck_realm_breakthrough_ready": &"g1",
	&"bottleneck_resource_shortage": &"g1",
	&"bottleneck_wilderness_opportunity": &"g1",
	&"bottleneck_stability_risk": &"g1",
	&"bottleneck_unknown_world": &"g4",
	&"bottleneck_knowledge_gap": &"g3",
	&"bottleneck_information_gap": &"g3",
	&"bottleneck_organization_capacity": &"g5",
	&"bottleneck_junior_development": &"g5",
	&"bottleneck_social_connection": &"g6",
	&"bottleneck_lifespan_extension": &"g7",
}
const CATEGORY_TO_SLOT: Dictionary = {
	&"cultivation": &"g1",
	&"survival": &"g2",
	&"knowledge": &"g3",
	&"exploration": &"g4",
	&"organization": &"g5",
	&"relationship": &"g6",
}
const STEP_KIND_FALLBACK_SLOT: Dictionary = {
	&"recover": &"g2",
	&"mentor": &"g6",
	&"socialize": &"g6",
	&"study": &"g3",
	&"inquire": &"g3",
	&"organization_support": &"g5",
	&"maintain": &"g5",
	&"gather_resource": &"g1",
	&"move_resource": &"g1",
	&"move_hunt": &"g1",
	&"attempt_challenge": &"g1",
	&"substage_breakthrough": &"g1",
	&"realm_breakthrough": &"g1",
	&"study_technique": &"g8",
	&"move_base": &"g1",
	&"cultivate": &"g1",
	&"move_explore": &"g4",
	&"use_lifespan_pill": &"g7",
}

# —— W_need 矩阵（§6.3，已拍板 + 按「目的接近度」补全 + 2026-08-11 修底座）——
# 轴线基础权重 [0.2, 3.0]：life_axis → {槽: 权重}；未列槽默认 1.0。
# 2026-08-11 修底座（验收实证）：explore_world g4 3.0→2.6（探索叠乘 3.0×1.8×1.5=8.1
# 碾压修炼 0.86，垄断 45.7%）、g6 0.8→1.2（社交翻倍 2.4）、g1 1.5→1.6（修炼 3.2）；
# self_ascension g4 1.8→1.4（修炼者不被探索带偏）。三槽分差 9:1 → ~3:1。
const AXIS_BASE_WEIGHTS: Dictionary = {
	# 2026-08-12 重构（2.1 研习排产调优）：g8 独立研习槽权重全面提升，使"研读功法"在
	# 各生命轴都成为有竞争力的候选（原 g8 在多数轴仅 1.1~1.6，被社交/探索碾压，
	# 导致 60 月仅 ~15 次研习、突破全章掌握≥4 长期 FAIL）。self_ascension 提到 3.4
	# （略高于修炼 g1=3.0，使研习与修炼在"自我提升"轴内合理分流）；其余轴提到 ~2.0~2.4。
	&"life_axis_self_ascension": {&"g1": 3.0, &"g4": 1.4, &"g3": 1.2, &"g2": 1.0, &"g5": 0.6, &"g6": 0.6, &"g7": 1.8, &"g8": 3.4},
	&"life_axis_strengthen_organization": {&"g5": 3.0, &"g6": 1.8, &"g1": 1.2, &"g3": 1.0, &"g4": 0.8, &"g2": 1.0, &"g7": 1.2, &"g8": 2.2},
	&"life_axis_explore_world": {&"g4": 2.6, &"g1": 1.6, &"g3": 1.5, &"g2": 0.9, &"g5": 0.8, &"g6": 1.2, &"g7": 1.5, &"g8": 2.2},
	# 旧别名兼容（Pkg-2 改名前的存档/数据）
	&"life_axis_seek_freedom": {&"g4": 2.6, &"g1": 1.6, &"g3": 1.5, &"g2": 0.9, &"g5": 0.8, &"g6": 1.2, &"g7": 1.5, &"g8": 2.2},
	&"life_axis_support_juniors": {&"g5": 3.0, &"g6": 2.0, &"g1": 1.2, &"g3": 1.0, &"g4": 0.8, &"g2": 1.0, &"g7": 1.3, &"g8": 2.0},
	&"life_axis_preserve_stability": {&"g2": 3.0, &"g1": 1.5, &"g5": 1.2, &"g3": 0.8, &"g6": 1.0, &"g4": 0.6, &"g7": 3.0, &"g8": 2.0},
	&"life_axis_pursue_knowledge": {&"g3": 3.0, &"g4": 1.8, &"g1": 1.2, &"g5": 0.8, &"g6": 0.8, &"g2": 1.0, &"g7": 1.3, &"g8": 2.4},
}

# 人格乘子（§6.3）：维度 → {槽: pair_value}。
# pair_value 为该维度=100 时的乘子；维度=50（中性）→ 1.0；维度=0 → 2−pair_value。
# 公式：mult = 1.0 + (pair_value − 1.0) × (value − 50)/50，再 clamp [0.4, 2.5]。
# 槽乘子 = 各适用维度乘子之积（clamp [0.4, 2.5]）。time_preference/promise_keeping
# 不进槽权重（§6.3），走合法性/正交通道。
const PERSONALITY_SLOT_MULTIPLIERS: Dictionary = {
	&"risk_taking": {&"g1": 2.0, &"g4": 1.8, &"g2": 0.5, &"g6": 1.2, &"g7": 1.3, &"g8": 1.4},
	&"ambition": {&"g1": 2.0, &"g5": 1.5, &"g3": 1.2, &"g8": 1.3},
	&"curiosity": {&"g3": 2.0, &"g4": 1.5, &"g8": 1.6},
	&"sociability": {&"g6": 2.0},
	&"suspicion": {&"g6": 0.6, &"g1": 1.2},
}

# —— 人格域调制（§6.1）——
# 槽内调制范围 [0.5, 1.5]（±50%）：足够打破同槽平局、让人格决定"同槽内选哪条"，
# 又远小于槽间 W_need 差异（可达 7.5 倍），不喧宾夺主。
const DOMAIN_MODULATION_MIN: float = 0.5
const DOMAIN_MODULATION_MAX: float = 1.5
const DOMAIN_MODULATION_SCALE: float = 0.1
const DOMAIN_DIMENSION_COLUMNS: Dictionary = {
	"risk_taking": "risk_weight",
	"ambition": "ambition_weight",
	"time_preference": "time_weight",
	"promise_keeping": "promise_weight",
	"suspicion": "suspicion_weight",
}
# —— 选中议题直接响应优先（§4.5.2 已拍板「A 路线急性事件作优先级 boost」的实现落点）——
# G2 重伤已有硬地板（EMERGENCY=1000）；秘境/威胁（挑战/追猎）无等价机制，
# 若不给直接响应候选任何优势，它们在槽内与常备采集同分、被 sort_order 压死——
# 实测 24 月生命周期战斗归零（m51 回归暴露）。此处对"直接响应选中议题"的候选
# （provider 数据驱动置 issue_relevance=2，即 issue_type_id 匹配）施加乘性优先 ×1.5，
# 保证急性机会能压过同槽常备选项，但不覆盖 G2 硬地板（EMERGENCY 仍绝对置顶）。
const DIRECT_RESPONSE_BOOST: float = 1.5


func _init(catalog: ConfigCatalog = null) -> void:
	_gap_evaluator = SLOT_GAP_EVALUATOR_SCRIPT.new(catalog)


func score(world_state: WorldState, character: Variant, candidates: Array[Dictionary]) -> Array[Dictionary]:
	if OS.get_environment("GW_AB_LEGACY_SCORER") == "1":
		return score_legacy(character, candidates)
	var personality: Dictionary = character.decision_state.personality.get_effective_values()
	var gaps: Dictionary = _gap_evaluator.all_gaps(world_state, character)
	var life_axis: StringName = character.decision_state.life_axis_definition_id
	var readiness: bool = _gap_evaluator.breakthrough_ready(world_state, character)
	var g2_emergency: bool = _gap_evaluator.is_g2_emergency(world_state, character)
	var result: Array[Dictionary] = []
	for raw_candidate: Dictionary in candidates:
		var candidate: Dictionary = raw_candidate.duplicate(true)
		var slot: StringName = route_b_map(candidate)
		var gap: float = clampf(float(gaps.get(slot, 0.0)), 0.0, 1.0)
		var need: float = w_need(life_axis, slot, personality)
		var curve_value: float = curve_slot(slot, gap, readiness)
		var domain_mod: float = _domain_modulation(candidate, personality)
		var response_boost: float = DIRECT_RESPONSE_BOOST if int(candidate.get("issue_relevance", 0)) >= 2 else 1.0
		# W7：need×curve×domain×boost 整体 ×10 放大量纲（见常量注释）。
		var base_score: float = need * curve_value * domain_mod * response_boost * 10.0
		if slot == &"g2" and g2_emergency:
			base_score = float(EMERGENCY_SCORE)
		var expected_job_type: StringName = _job_type_for_step(StringName(candidate["plan_step_kind"]))
		var satiation_penalty: int = _satiation_penalty(character.decision_state.jobs, expected_job_type)
		var social_frustration_penalty: int = 0
		if expected_job_type == &"socialize":
			social_frustration_penalty = _social_frustration_penalty(character.decision_state.jobs)
		var total: int = int(round(base_score)) + satiation_penalty + social_frustration_penalty
		candidate["score"] = total
		candidate["continuity_bonus"] = 0  # 字段保留（rolling_plan_builder/策略状态 schema 兼容），数值恒 0
		candidate["score_factors"] = _score_factors(personality, slot, gap, need, curve_value, domain_mod, response_boost, satiation_penalty, social_frustration_penalty)
		result.append(candidate)
	return result


# —— 新内核公共子项（独立可测）——

func route_b_map(candidate: Dictionary) -> StringName:
	var bottleneck: StringName = StringName(candidate.get("bottleneck_id", ""))
	if BOTTLENECK_TO_SLOT.has(bottleneck):
		return BOTTLENECK_TO_SLOT[bottleneck]
	var category: StringName = StringName(candidate.get("goal_category", ""))
	if CATEGORY_TO_SLOT.has(category):
		return CATEGORY_TO_SLOT[category]
	var step: StringName = StringName(candidate.get("plan_step_kind", ""))
	return STEP_KIND_FALLBACK_SLOT.get(step, &"g1")


func w_need(life_axis: StringName, slot: StringName, personality: Dictionary) -> float:
	var axis_weights: Dictionary = AXIS_BASE_WEIGHTS.get(life_axis, {})
	var axis_base: float = float(axis_weights.get(slot, 1.0))
	return clampf(axis_base * _personality_mult_for_slot(personality, slot), 0.0, 12.0)


func curve_slot(slot: StringName, gap: float, g1_ready: bool) -> float:
	match slot:
		&"g1":
			# 2026-08-11 修底座第二轮：指数 0.9 → 0.6。第一轮 0.9 实测修炼仅 2.9%
			# （目标 15-20%）——初始人口修为 75%+（gap=0.25）→ curve=0.287 仍压死，
			# 修为不涨 → 突破永不达标（死锁）。0.6：gap=0.25→0.435、0.5→0.66、
			# 0.8→0.87，修为 75% 者修炼分×1.5，配合就绪加成可达冲刺。
			return pow(gap, 0.6) + (0.6 if g1_ready else 0.0)
		&"g2":
			# 硬地板：紧急时由 score() 直接置 EMERGENCY；未触发仅极低权重。
			return 0.25 * gap
		&"g3":
			return 1.0 - pow(1.0 - gap, 2.0)
		&"g4", &"g5":
			return 1.0 - pow(1.0 - gap, 1.5)
		&"g6":
			return gap
		&"g7":
			return gap
		&"g8":
			# 研习：线性保底曲线（2026-08-12 主循环节拍修复）。
			# 旧 pow(gap,0.8)：掌握越多 gap 越小 curve 越跌（3本后 gap=0.25→curve 0.33）→ 研习被挤出竞争
			# → 永远凑不齐 4 本突破门槛。改 0.6+0.4*gap：0 掌握=1.0、3 本掌握=0.7，趁热打铁连续性。
			return 0.6 + 0.4 * gap
	return gap


func _personality_mult_for_slot(personality: Dictionary, slot: StringName) -> float:
	var mult := 1.0
	for dim: Variant in PERSONALITY_SLOT_MULTIPLIERS:
		var pairs: Dictionary = PERSONALITY_SLOT_MULTIPLIERS[dim]
		if not pairs.has(slot):
			continue
		var value: float = float(personality.get(dim, 50))
		var pair_value: float = float(pairs[slot])
		var dim_mult: float = 1.0 + (pair_value - 1.0) * (value - 50.0) / 50.0
		mult *= clampf(dim_mult, 0.4, 2.5)
	return clampf(mult, 0.4, 2.5)


# 人格域调制（§6.1）：候选自身人格亲和（CSV 旧 weight 列复用）做槽内乘性调制。
# 同槽候选在 gap/W/curve 上完全同分，此项是"同槽内选哪条"的人格决胜项；
# 范围 [0.5,1.5]，远小于槽间 W_need 差异，槽权仍是主驱动。
func _domain_modulation(candidate: Dictionary, personality: Dictionary) -> float:
	var mod := 1.0
	for dim: Variant in DOMAIN_DIMENSION_COLUMNS:
		var column: String = DOMAIN_DIMENSION_COLUMNS[dim]
		var weight := int(candidate.get(column, 0))
		if weight == 0:
			continue
		var value: float = float(personality.get(dim, 50))
		mod += (value - 50.0) / 50.0 * float(weight) * DOMAIN_MODULATION_SCALE
	return clampf(mod, DOMAIN_MODULATION_MIN, DOMAIN_MODULATION_MAX)


func _score_factors(
	personality: Dictionary, slot: StringName, gap: float, need: float, curve_value: float,
	domain_mod: float, response_boost: float, satiation_penalty: int, social_frustration_penalty: int
) -> Dictionary:
	return {
		"ambition": int(personality.get("ambition", 50)),
		"continuity_bonus": 0,
		"curve": snappedf(curve_value, 0.001),
		"curiosity": int(personality.get("curiosity", 50)),
		"domain_mod": snappedf(domain_mod, 0.001),
		"gap": snappedf(gap, 0.001),
		"need": snappedf(need, 0.001),
		"promise_keeping": int(personality.get("promise_keeping", 50)),
		"response_boost": response_boost,
		"risk_taking": int(personality.get("risk_taking", 50)),
		"satiation_penalty": satiation_penalty,
		"slot": String(slot),
		"sociability": int(personality.get("sociability", 50)),
		"social_frustration_penalty": social_frustration_penalty,
		"suspicion": int(personality.get("suspicion", 50)),
		"time_preference": int(personality.get("time_preference", 50)),
	}


func _satiation_penalty(jobs: Array, expected_job_type: StringName) -> int:
	if expected_job_type.is_empty():
		return 0
	var consecutive := _recent_consecutive_same_job_count(jobs, expected_job_type)
	if consecutive <= 0:
		return 0
	var thresholds: Array = SATIATION_BY_JOB_TYPE.get(expected_job_type, DEFAULT_SATIATION)
	var start_after := int(thresholds[0])
	var hard_limit := int(thresholds[1])
	if consecutive >= hard_limit:
		return SATIATION_HARD_PENALTY
	if consecutive > start_after:
		return -((consecutive - start_after) * SATIATION_PENALTY_PER_ACTION)
	return 0


func _social_frustration_penalty(jobs: Array) -> int:
	# W7：同步 ×10（与 satiation 惩罚同量纲），社交挫败强踢。
	if _recent_social_frustration_count(jobs) >= 3:
		return -1200
	return 0


func _recent_social_frustration_count(jobs: Array) -> int:
	var result := 0
	for index: int in range(jobs.size() - 1, -1, -1):
		var job: Variant = jobs[index]
		if job.status not in [&"succeeded", &"failed", &"interrupted", &"cancelled"]:
			continue
		if String(job.fallback_reason_code) in [&"no_colocated_social_target", &"seeking_social_target", &"no_social_target_anywhere"]:
			result += 1
		elif job.job_type == &"socialize":
			break
		elif job.job_type != &"move" and job.job_type != &"study":
			break
		if result >= 3:
			break
	return result


func _recent_consecutive_same_job_count(jobs: Array, expected_job_type: StringName) -> int:
	if expected_job_type.is_empty():
		return 0
	var result := 0
	for index: int in range(jobs.size() - 1, -1, -1):
		var job: Variant = jobs[index]
		if job.status not in [&"succeeded", &"failed", &"interrupted", &"cancelled"]:
			continue
		if job.source_organization_task_runtime_id > 0 or job.source_organization_decision_runtime_id > 0:
			break
		if job.is_fallback:
			break  # fallback 不是人物的真实选择，不计入连续投入
		if job.job_type != expected_job_type:
			break
		result += 1
	return result


func _job_type_for_step(step_kind: StringName) -> StringName:
	match step_kind:
		&"cultivate": return &"cultivate"
		&"recover": return &"recover"
		&"mentor", &"socialize": return &"socialize"
		&"organization_support", &"maintain": return &"routine"
		&"move_explore", &"move_resource", &"move_base", &"move_hunt": return &"move"
		&"gather_resource": return &"gather_resource"
		&"study", &"inquire": return &"information"
		&"attempt_challenge": return &"wilderness_challenge"
		&"study_technique": return &"study_technique"
		&"write_technique": return &"write_technique"
	return &""


# —— 旧内核（A/B 对照用，GW_AB_LEGACY_SCORER=1 时启用；T2 通过后删除）——

func score_legacy(character: Variant, candidates: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var personality: Dictionary = character.decision_state.personality.get_effective_values()
	for raw_candidate: Dictionary in candidates:
		var candidate: Dictionary = raw_candidate.duplicate(true)
		var factors := {
			"base_score": int(candidate.get("base_score", 0)),
			"risk_taking": _personality_factor(personality, "risk_taking", int(candidate["risk_weight"])),
			"ambition": _personality_factor(personality, "ambition", int(candidate["ambition_weight"])),
			"time_preference": _personality_factor(personality, "time_preference", int(candidate["time_weight"])),
			"promise_keeping": _personality_factor(personality, "promise_keeping", int(candidate["promise_weight"])),
			"suspicion": _personality_factor(personality, "suspicion", int(candidate["suspicion_weight"])),
		}
		var continuity_bonus := 0
		if character.decision_state.current_strategy_definition_id == StringName(candidate["strategy_id"]):
			continuity_bonus = 16
		factors["continuity_bonus"] = continuity_bonus
		var issue_relevance := int(candidate.get("issue_relevance", 0))
		if issue_relevance >= 2:
			factors["issue_relevance"] = 25
		else:
			factors["issue_relevance"] = issue_relevance * 10
		var step_kind := StringName(candidate["plan_step_kind"])
		var resource_need := 0
		if step_kind in [&"gather_resource", &"move_resource", &"move_explore", &"attempt_challenge", &"move_hunt"]:
			var scarce: bool = character.cultivation_state.immortal_rice_units < character.livelihood_state.target_resource_units
			resource_need = 15 if scarce else -14
		factors["resource_need"] = resource_need
		factors["growth_ladder"] = 25 if bool(candidate.get("growth_ladder_blocked", false)) else 0
		var expected_job_type := _job_type_for_step(step_kind)
		var consecutive := _recent_consecutive_same_job_count(character.decision_state.jobs, expected_job_type)
		var satiation_penalty := 0
		if consecutive > 0:
			var thresholds: Array = SATIATION_BY_JOB_TYPE.get(expected_job_type, DEFAULT_SATIATION)
			var start_after := int(thresholds[0])
			var hard_limit := int(thresholds[1])
			if consecutive >= hard_limit:
				satiation_penalty = SATIATION_HARD_PENALTY
			elif consecutive > start_after:
				satiation_penalty = -((consecutive - start_after) * SATIATION_PENALTY_PER_ACTION)
		factors["satiation_penalty"] = satiation_penalty
		var social_frustration_penalty := 0
		if expected_job_type == &"socialize":
			if _recent_social_frustration_count(character.decision_state.jobs) >= 3:
				social_frustration_penalty = -120
		factors["social_frustration_penalty"] = social_frustration_penalty
		var total := 0
		for value: Variant in factors.values():
			total += int(value)
		candidate["score"] = total
		candidate["score_factors"] = factors
		candidate["continuity_bonus"] = continuity_bonus
		result.append(candidate)
	return result


func _personality_factor(personality: Dictionary, key: String, weight: int) -> int:
	return int((int(personality.get(key, 50)) - 50) * weight / 10.0)
