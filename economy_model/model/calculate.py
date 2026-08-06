#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
经济数值模型 —— 主计算脚本（第二版）
修正点：
  1. 大境界内 3 个小节点独立数值（不复制），各小节点突破均会失败
  2. 境界越高攒满时间越长（总修为需求随境界递增）
  3. 产出核算含野外资源点 + 采集率（A90%/B70%/C60%，存在未采光空转）

用法：python calculate.py
输出：output/*.csv + output/data.js（供网页呈现）
"""
import csv
import json
import os
from pathlib import Path

from cultivation_supply import build as build_cultivation_supply

BASE = Path(__file__).resolve().parent.parent  # economy_model/
CONFIG = BASE / "config"
OUTPUT = BASE / "output"

MONTHS_PER_YEAR = 12
DAYS_PER_YEAR = 365


def load_csv(name):
    path = CONFIG / name
    with open(path, encoding="utf-8") as f:
        return list(csv.DictReader(f))


def load_consumption():
    rows = load_csv("consumption.csv")
    result = {}
    for r in rows:
        try:
            result[r["parameter"]] = float(r["value"])
        except (TypeError, ValueError):
            result[r["parameter"]] = r["value"]  # 保留非数值（如列表）
    return result


def load_population():
    rows = load_csv("population.csv")
    total = 0
    territory = 0
    for r in rows:
        total += int(r["member_count"])
        territory += int(r["territory_cells"])
    return rows, total, territory


def realm_share_by_rank():
    """当前已知境界分布（演化加速后的建局假设，先粗配）：
    胎息35% / 练气30% / 筑基20% / 紫府15%（待校准）
    """
    return {0: 0.35, 1: 0.30, 2: 0.20, 3: 0.15}


def main():
    os.makedirs(OUTPUT, exist_ok=True)
    pop_rows, total_pop, territory_cells = load_population()
    realms = load_csv("realm_progression.csv")
    nodes = load_csv("resource_nodes.csv")
    production = load_csv("territory_production.csv")
    cons = load_consumption()
    cultivation_supply = build_cultivation_supply(BASE, OUTPUT)
    cultivation_book_by_stage = {r["stage_id"]: r for r in cultivation_supply["books"]}
    growth_book_stage_by_rank = {0: "to_qi", 1: "to_foundation", 2: "to_zifu"}

    # ---- 第一步：人口画像（按大境界分层）----
    share = realm_share_by_rank()
    realm_pop = {int(r["rank"]): int(total_pop * share.get(int(r["rank"]), 0.1)) for r in realms}
    allocated = sum(realm_pop.values())
    realm_pop[0] += total_pop - allocated

    # ---- 修炼速度（每年修炼次数 × 每次修为）----
    progress_gain = cons["cultivation_progress_gain"]
    cultivation_days = cons["cultivation_days"]
    effective_ratio = 0.60  # 有效修炼时间占比（考虑移动/其他行为/突破期）
    yearly_cultivations = (DAYS_PER_YEAR / cultivation_days) * effective_ratio
    yearly_progress = yearly_cultivations * progress_gain
    yearly_rice_cost = yearly_cultivations * cons["rice_per_cultivation"]

    # ---- 修正1+2：各境界小节点独立需求 + 总需求递增 ----
    realm_rows = []
    for r in realms:
        rank = int(r["rank"])
        n = realm_pop.get(rank, 0)
        # 三个小节点各自所需修为（独立数值，不复制）
        substage_progress = [
            float(r["substage_1_progress"]),
            float(r["substage_2_progress"]),
            float(r["substage_3_progress"]),
        ]
        # 大境界突破所需修为（跨越到下一大境界）
        realm_break_progress = float(r["realm_breakthrough_progress"])
        # 该大境界内总修为需求 = 3 小节点 + 大境界突破
        total_required = sum(substage_progress) + realm_break_progress
        # 每个小节点突破失败率（暂定：低阶低、高阶高，待校准）
        fail_rate = 0.20 + rank * 0.10  # 20%/30%/40%/50%
        # 期望尝试次数（含失败重来）≈ 1/(1-失败率)，失败损失 30-60% 修为
        fail_loss_ratio = 0.30 + rank * 0.10  # 30%/40%/50%/60%
        # 期望有效修为消耗（考虑失败损失）：
        # 每小节点：成功需 substage_progress，失败平均损失 fail_loss_ratio×substage_progress×失败次数
        expected_per_substage = 0
        for sp in substage_progress:
            # 期望尝试次数 = 1/(1-fail_rate)
            attempts = 1.0 / (1.0 - fail_rate)
            # 每次失败损失 fail_loss_ratio × sp，失败 attempts-1 次
            expected_per_substage += sp + (attempts - 1) * fail_loss_ratio * sp
        expected_total = expected_per_substage + realm_break_progress
        # 攒满时间（年）= 期望总修为需求 / 年修炼进度
        years_to_full = expected_total / yearly_progress if yearly_progress > 0 else 999
        realm_rows.append({
            "rank": rank,
            "realm": r["display_name"],
            "population": n,
            "substage_requirements": substage_progress,
            "realm_break_progress": realm_break_progress,
            "fail_rate": round(fail_rate, 2),
            "expected_total_progress": round(expected_total, 0),
            "years_to_full": round(years_to_full, 1),
            "yearly_rice_cost_per_person": round(yearly_rice_cost, 0),
            "substage_qi_costs": [float(r["substage_qi_cost_1"]), float(r["substage_qi_cost_2"]), float(r["substage_qi_cost_3"])],
            "realm_break_qi_cost": float(r["realm_breakthrough_qi_cost"]),
        })

    # ---- 第三步半：成长时间线核算（120年 = 胎息+练气+筑基，突破进紫府）----
    # 时间分配（低境界快、高境界慢）
    realm_years = {0: 20, 1: 40, 2: 60}  # 胎息/练气/筑基（年）
    anchor_total = sum(realm_years.values())  # 120
    # 各境界成功率（代码现状）：小阶段 75%，大境界 80/65/50/45%
    substage_success = 0.75
    realm_success = {0: 0.80, 1: 0.65, 2: 0.50, 3: 0.45}
    # 失败扣修为比例（设计 30-60%）
    fail_loss = {0: 0.30, 1: 0.40, 2: 0.50, 3: 0.60}
    # 突破耗时（代码）：小阶段 20 天，大境界 45 天
    substage_days = 20
    realm_break_days = 45
    # 有效修炼时间占比（扣除突破耗时/养伤/等待/其他行为）：约 70%
    cultivate_ratio = 0.70
    growth_rows = []
    for rank in [0, 1, 2]:
        r = realms[rank]
        years = realm_years[rank]
        substage_progress = [float(r["substage_1_progress"]), float(r["substage_2_progress"]), float(r["substage_3_progress"])]
        realm_break_progress = float(r["realm_breakthrough_progress"])
        # 突破耗时（年）：3 小阶段 + 1 大境界，含失败重试
        break_attempts_sub = 1.0 / substage_success
        break_attempts_realm = 1.0 / realm_success[rank]
        break_years = (3 * break_attempts_sub * substage_days + break_attempts_realm * realm_break_days) / 365.0
        # 可用修炼时间（年）= 总时间 - 突破耗时，再乘有效修炼占比
        cultivate_years = max(1.0, (years - break_years) * cultivate_ratio)
        # 期望总修为需求（含失败损失）：每小节点 = 需求 + 失败补偿，大境界同理
        expected_progress = 0.0
        for sp in substage_progress:
            attempts = 1.0 / substage_success
            expected_progress += sp + (attempts - 1) * fail_loss[rank] * sp
        attempts_r = 1.0 / realm_success[rank]
        expected_progress += realm_break_progress + (attempts_r - 1) * fail_loss[rank] * realm_break_progress
        # 反推修炼速度（修为/年）
        speed_per_year = expected_progress / cultivate_years
        speed_per_90d = speed_per_year / (365.0 / 90.0)
        book_gate = cultivation_book_by_stage[growth_book_stage_by_rank[rank]]
        growth_rows.append({
            "rank": rank,
            "realm": r["display_name"],
            "years": years,
            "break_years": round(break_years, 1),
            "cultivate_years": round(cultivate_years, 1),
            "expected_progress": round(expected_progress, 0),
            "speed_per_year": round(speed_per_year, 0),
            "speed_per_90d": round(speed_per_90d, 0),
            "book_mastery_years": book_gate["expected_mastery_years"],
            "book_gate_headroom_years": book_gate["headroom_years"],
            "book_gate_status": "PASS" if book_gate["expected_mastery_years"] <= years else "FAIL",
        })

    # ---- 第三步半2：人口循环核算（补员 vs 死亡稳态）----
    # 死亡：按境界人口 × 寿元倒数（自然死亡）+ 突破死亡粗估
    realm_share_pop = {0: 0.35, 1: 0.30, 2: 0.20, 3: 0.15}
    lifespan = {0: 55, 1: 75, 2: 105, 3: 160}
    base_pop = cons["population_base"]
    # 模拟 30 年（6 个 5 年批次），看稳态
    sim_pop = base_pop
    pop_history = [base_pop]
    for _batch in range(6):
        death5 = 0.0
        for r, s in realm_share_pop.items():
            death5 += (sim_pop * s) / lifespan[r] * cons["recruit_interval_years"]
        # 补员分档
        if sim_pop <= cons["recruit_low_min"]:
            recruit = (cons["recruit_low_min_new"] + cons["recruit_low_max_new"]) / 2.0
        elif sim_pop <= cons["recruit_stable_max"]:
            recruit = (cons["recruit_stable_min_new"] + cons["recruit_stable_max_new"]) / 2.0
        else:
            recruit = cons["recruit_high_new"]
        sim_pop = sim_pop - death5 + recruit
        pop_history.append(round(sim_pop, 1))
    pop_final = pop_history[-1]
    pop_drift = pop_final - base_pop
    pop_stable = abs(pop_drift) <= base_pop * 0.10  # ±10% 内稳定

    # ---- 第三步半3：行为时间分配核算（散修三等分 + 含移动）----
    # 一年 365 天，散修三等分
    days_per_year = 365
    scatter_cultivate_days = days_per_year * cons["time_share_cultivate"]
    scatter_resource_days = days_per_year * cons["time_share_resource"]
    scatter_social_days = days_per_year * cons["time_share_social"]
    # 含移动的行为耗时（移动归并到目的行为）
    cultivate_days_incl = 30  # 修炼就地，无移动（30天上限）
    gather_travel_days = cons["travel_gather_cells"] * cons["move_days_per_cell"]
    gather_days_incl = 15 + gather_travel_days
    challenge_days_incl = 30 + cons["travel_challenge_cells"] * cons["move_days_per_cell"]
    # 散修年资源获取次数（采集+挑战）
    scatter_gather_count = scatter_resource_days / gather_days_incl
    # 修炼次数/年
    scatter_cultivate_count = scatter_cultivate_days / 30
    # 宗门弟子：任务置换部分资源/人际时间
    org_task_days = scatter_resource_days * cons["task_time_swap_ratio"] + scatter_social_days * cons["task_time_swap_ratio"] * 0.5
    org_cultivate_days = scatter_cultivate_days + (scatter_resource_days + scatter_social_days - org_task_days) * 0.3  # 置换省下的时间部分回流修炼
    org_cultivate_count = org_cultivate_days / 30

    # ---- 第三步半4：知识经济核算（知识点升级时间线）----
    # 知识点升满：120 天总耗时，24 次研究（5天/次），档位次数递增 4/5/7/8
    research_days = cons["research_days"]
    knowledge_full_days = cons["knowledge_full_days"]
    tier_progress_raw = [int(x) for x in str(cons["knowledge_tier_progress"]).split("|")]
    total_research = sum(tier_progress_raw)
    # 知识升级时间线
    knowledge_rows = []
    cumulative_days = 0
    for i, cnt in enumerate(tier_progress_raw):
        tier_days = cnt * research_days
        cumulative_days += tier_days
        gain = 100.0 / cnt
        knowledge_rows.append({
            "tier_from": i,
            "tier_to": i + 1,
            "research_count": cnt,
            "tier_days": tier_days,
            "cumulative_days": cumulative_days,
            "per_research_gain": round(gain, 1),
        })
    # 一个人一年能研究几次（行为时间中人际/对抗块的一部分）
    # 假设研究占人际/对抗块的一半
    research_per_year = scatter_social_days * 0.5 / research_days
    # 一年能升满几个知识点
    knowledge_per_year = scatter_social_days * 0.5 / knowledge_full_days

    # ---- 第三步半5：总装校验（全模型自洽性检查）----
    # ① 修炼-成长校验：年修为总产出 vs 成长需求
    scatter_pop = sum(int(r["member_count"]) for r in pop_rows if r["organization_id"] == "scatter")
    org_pop = total_pop - scatter_pop
    # 年修炼次数（混合：散修4.0 + 宗门5.5）
    avg_cultivate_count = (scatter_pop * scatter_cultivate_count + org_pop * org_cultivate_count) / total_pop
    yearly_progress_output = avg_cultivate_count * cons["cultivation_progress_gain"] * total_pop
    # 成长需求：120年到紫府 = 总需求 93285，平均每年需 93285/120 ≈ 777 修为/人
    growth_need_per_person = 93285 / 120.0
    growth_supply_per_person = avg_cultivate_count * cons["cultivation_progress_gain"]
    growth_check = growth_supply_per_person >= growth_need_per_person
    # ② 修炼口粮校验：年修炼次数 × 每次仙稻消耗
    yearly_cultivate_total = avg_cultivate_count * total_pop
    rice_cost_cultivation = yearly_cultivate_total * cons["rice_per_cultivation"]
    # （rice_surplus_after_cultivation 在产出核算后计算）

    # ---- 第四步：世界资源需求 ----
    total_yearly_rice_demand = sum(r["population"] * r["yearly_rice_cost_per_person"] for r in realm_rows)
    # 仙炁需求：高阶资源——胎息/练气不耗仙炁，筑基起才消耗
    # 假设每 ~8 年完成一次大境界（含小节点），粗略：人口×总仙炁需求/周期
    total_yearly_qi_demand = 0
    for r in realm_rows:
        rank = r["rank"]
        n = r["population"]
        if n == 0:
            continue
        if rank < 2:  # 胎息(0)/练气(1)不耗仙炁
            continue
        substage_qi = sum(r["substage_qi_costs"])
        realm_qi = r["realm_break_qi_cost"]
        total_qi_per_realm = substage_qi + realm_qi
        period_years = max(3.0, r["years_to_full"] + 1.0)
        total_yearly_qi_demand += n * total_qi_per_realm / period_years
    # 仙炁加速修炼：筑基以上修炼时可选耗仙炁提速（设计已确认）
    # 假设筑基+人口中 50% 用仙炁加速，每次修炼耗 1 仙炁
    qi_accel_ratio = 0.50
    qi_accel_cost_per_cultivation = cons["qi_accel_cost_per_cultivation"]
    for r in realm_rows:
        rank = r["rank"]
        if rank >= 2:
            n = r["population"]
            total_yearly_qi_demand += n * yearly_cultivations * qi_accel_ratio * qi_accel_cost_per_cultivation
    # 仙炁修炼口粮：筑基以上每次修炼必耗仙炁（高阶修炼资源）
    qi_cultivation_cost = cons["qi_per_cultivation"]
    for r in realm_rows:
        rank = r["rank"]
        if rank >= 2:
            n = r["population"]
            total_yearly_qi_demand += n * yearly_cultivations * qi_cultivation_cost

    # ---- 第五步：产出核算 ----
    # 领地：丰度分布 poor/normal/rich = 30%/50%/20%，全进宗门组织口袋
    tier_dist = {"poor": 0.30, "normal": 0.50, "rich": 0.20}
    yearly_rice_supply_territory = 0
    yearly_qi_supply_territory = 0
    for p in production:
        tier = p["abundance_tier"]
        share_t = tier_dist.get(tier, 0)
        yearly_rice_supply_territory += territory_cells * share_t * float(p["rice_per_month"]) * MONTHS_PER_YEAR
        yearly_qi_supply_territory += territory_cells * share_t * float(p["qi_per_month"]) * MONTHS_PER_YEAR

    # 野外资源点（修正3）：考虑采集率（空转/未采光）
    # 世界同时存在的资源点数：40 人世界 8x8=64 格地图，约 21 个节点（密度合理：平均3格一个）
    # 每个节点每季度能被采集的次数（采光前），采集率 = 实际被采比例
    yearly_rice_supply_nodes = 0
    yearly_qi_supply_nodes = 0
    node_details = []
    for nd in nodes:
        tier = nd["node_tier"]
        count = int(nd["node_count"])
        gather_rate = float(nd["gather_rate_assumed"])  # A90% B70% C60%
        capacity = int(nd["gather_capacity"])
        respawn_weeks = float(nd["respawn_weeks"])
        # 每个节点年采集次数 = 容量 × 采集率 × (52周/重生周)
        yearly_gathers_per_node = capacity * gather_rate * (52.0 / respawn_weeks)
        rice = yearly_gathers_per_node * count * float(nd["rice_per_gather"])
        qi = yearly_gathers_per_node * count * float(nd["qi_per_gather"])
        yearly_rice_supply_nodes += rice
        yearly_qi_supply_nodes += qi
        node_details.append({
            "tier": tier,
            "node_count": count,
            "gather_rate": gather_rate,
            "capacity": capacity,
            "yearly_rice": round(rice, 0),
            "yearly_qi": round(qi, 0),
        })

    yearly_rice_supply = yearly_rice_supply_territory + yearly_rice_supply_nodes
    yearly_qi_supply = yearly_qi_supply_territory + yearly_qi_supply_nodes

    # ---- 第五步半：宗门层转移支付核算（理解1：工资/报酬=转移支付，非凭空产生）----
    # 宗门池收入 = 领地产出（全进宗门组织口袋）
    sect_pool_rice_income = yearly_rice_supply_territory
    # 宗门池支出 = 工资 + 任务报酬 + 扩地（扩地一次性，只在建设年发生）
    # 宗门成员数（4 宗门）
    org_members = sum(int(r["member_count"]) for r in pop_rows if r["organization_id"] != "scatter")
    scatter_members = sum(int(r["member_count"]) for r in pop_rows if r["organization_id"] == "scatter")
    # 工资（每季度发，转移支付给组织弟子）——按身份等级分级
    tiers = load_csv("member_tiers.csv")
    salary_rice_per_year = 0
    tier_share = {}
    for t in tiers:
        share = float(t["share"])
        tier_share[t["tier_id"]] = share
        salary_rice_per_year += org_members * share * float(t["quarterly_salary_rice"]) * 4
    salary_qi_per_year = 0  # 仙炁高阶，不随工资发
    # 任务报酬：按领地块数 × 每格配额 × 每级报酬（任务也发给弟子，转移支付）
    task_low_per_year = territory_cells * cons["task_quota_per_cell_low"] * 4 * cons["task_reward_rice_low"]
    task_medium_per_year = territory_cells * cons["task_quota_per_cell_medium"] * 4 * cons["task_reward_rice_medium"]
    task_high_per_year = territory_cells * cons["task_quota_per_cell_high"] * 4 * cons["task_reward_rice_high"]
    task_reward_rice_per_year = task_low_per_year + task_medium_per_year + task_high_per_year
    # 扩地一次性建设费（假设每年扩 2 格，建设期投入）
    expansion_cost_per_year = 2 * cons["territory_expansion_rice"]
    # 宗门池年度支出合计
    sect_pool_rice_expense = salary_rice_per_year + task_reward_rice_per_year + expansion_cost_per_year
    sect_pool_qi_expense = salary_qi_per_year
    # 欠薪检查：宗门池收入 vs 支出（收入不足则欠薪/降发）
    sect_pool_rice_balance = sect_pool_rice_income - sect_pool_rice_expense
    sect_pool_qi_income = yearly_qi_supply_territory
    sect_pool_qi_balance = sect_pool_qi_income - sect_pool_qi_expense
    wage_shortfall = sect_pool_rice_balance < 0
    # 转移支付校验：工资+报酬+扩地 都从宗门池出（已从宗门池收入扣减），
    # 宏观总供给不受影响（转移支付不改总量），但个人可支配资源增加
    personal_rice_from_sect = salary_rice_per_year + task_reward_rice_per_year  # 转移给弟子

    # ---- 第五步半1.5：点券经济核算（任务发行 vs 商店回笼）----
    # 点券发行 = 任务数 × 每任务点券
    task_count_low = territory_cells * cons["task_quota_per_cell_low"] * 4
    task_count_medium = territory_cells * cons["task_quota_per_cell_medium"] * 4
    task_count_high = territory_cells * cons["task_quota_per_cell_high"] * 4
    token_issue_per_year = task_count_low * cons["task_token_low"] + task_count_medium * cons["task_token_medium"] + task_count_high * cons["task_token_high"]
    # 商店回笼：宗门获得掉落（击杀/挑战任务产出）上架 → 弟子花点券买 → 点券消失
    # 简单核算：假设商店消化与发行挂钩（回笼率假设 60%）
    token_redemption_ratio = 0.60
    token_redemption_per_year = token_issue_per_year * token_redemption_ratio
    token_net = token_issue_per_year - token_redemption_per_year

    # ---- 第五步半2：阶层分布验证（丰富/够用/不够用 vs 靶子）----
    # 细化模型：按境界×组织拆分，采集积极性引入分布（勤懒差异）
    # 资源点采集总量（野外，所有人竞争）
    nodes_total_rice = yearly_rice_supply_nodes
    nodes_total_qi = yearly_qi_supply_nodes
    node_share_per_person = nodes_total_rice / total_pop  # 资源点人均份额
    # 组织成员工资按等级拆分（从宗门池转移，人均按等级不同）
    salary_per_org_member = salary_rice_per_year / org_members if org_members > 0 else 0
    # 任务报酬人均（组织成员参与任务获得，非全员）
    task_per_org_member = task_reward_rice_per_year / org_members if org_members > 0 else 0
    # 各等级年薪（仙稻）
    tier_annual = {t["tier_id"]: float(t["quarterly_salary_rice"]) * 4 for t in tiers}
    # 人均年消耗（修炼仙稻，按境界不同：低阶消耗相同，筑基+额外仙炁不算入稻）
    avg_rice_cost = cons["rice_per_cultivation"] * yearly_cultivations

    # 采集积极性分布：勤懒差异（0.3~2.2，均值1.0）
    gather_tiers = [("lazy", 0.3, 0.25), ("normal", 1.0, 0.50), ("active", 2.2, 0.25)]

    # 境界×组织×（等级/采集）拆分
    rich_count = 0
    enough_count = 0
    scarce_count = 0
    tier_detail = []
    for pop_row in pop_rows:
        is_org = pop_row["organization_id"] != "scatter"
        members = int(pop_row["member_count"])
        if members == 0:
            continue
        dists = [float(x) for x in pop_row["realm_distribution"].split("|")]
        # 采集系数：组织弟子有工资 → 采集意愿低（×0.3）；散修靠采集（×1.0）
        gather_multiplier = 0.3 if is_org else 1.0
        # 组织级拆等级（L0-L4 各几人，人数守恒），每等级按境界分布分配（余数吸收）
        if is_org:
            org_tier_segments = []
            remaining = members
            tier_list = list(tiers)
            for i in range(len(tier_list) - 1, 0, -1):
                t = tier_list[i]
                tn = int(round(members * float(t["share"])))
                tn = min(tn, remaining)
                if float(t["share"]) >= 0.05 and tn == 0 and remaining >= 1:
                    tn = 1
                if tn > 0:
                    org_tier_segments.append((t["tier_id"], tn, tier_annual[t["tier_id"]]))
                    remaining -= tn
            if remaining > 0:
                org_tier_segments.append(("L0", remaining, tier_annual["L0"]))
        else:
            org_tier_segments = [("none", members, 0.0)]
        for rank, dist in enumerate(dists):
            cost = avg_rice_cost
            for tier_id, tier_n, tier_salary in org_tier_segments:
                # L3/L4 只放最高境界
                if tier_id in ("L3", "L4") and rank != len(dists) - 1:
                    continue
                if tier_id in ("L3", "L4"):
                    n = tier_n
                else:
                    # 该等级人数按境界分布分，末境界吸收余数
                    if rank == len(dists) - 1:
                        n = tier_n - sum(int(round(tier_n * d2)) for d2 in dists[:-1])
                    else:
                        n = int(round(tier_n * dist))
                if n <= 0:
                    continue
                # 单人（如宗主/长老）不拆 gather 段，避免重复计数
                if n == 1:
                    seg_list = [("single", 1.0, 1)]
                else:
                    seg_list = gather_tiers
                # 预计算 lazy/active 段（normal 吸收余数）
                if n >= 2:
                    lazy_seg = max(1, int(round(n * 0.25)))
                    active_seg = max(1, int(round(n * 0.25)))
                    normal_seg = n - lazy_seg - active_seg
                else:
                    lazy_seg = active_seg = 0
                    normal_seg = 0
                for gt_name, gt_factor, gt_share in seg_list:
                    if gt_name == "single":
                        seg_n = 1
                    elif gt_name == "lazy":
                        seg_n = lazy_seg
                    elif gt_name == "active":
                        seg_n = active_seg
                    else:  # normal：吸收余数，避免重复
                        seg_n = normal_seg
                    if seg_n <= 0:
                        continue
                    income = tier_salary + task_per_org_member + node_share_per_person * gt_factor * gather_multiplier
                    ratio = income / cost if cost > 0 else 0
                    if ratio > 1.3:
                        rich_count += seg_n
                        state = "rich"
                    elif ratio >= 0.8:
                        enough_count += seg_n
                        state = "enough"
                    else:
                        scarce_count += seg_n
                        state = "scarce"
                    tier_detail.append({
                        "org": pop_row["organization_id"],
                        "realm_rank": rank,
                        "tier_id": tier_id,
                        "gather_type": gt_name,
                        "count": seg_n,
                        "income": round(income, 0),
                        "cost": round(cost, 0),
                        "ratio": round(ratio, 2),
                        "state": state,
                    })

    # ---- 第六步：供需缺口 ----
    rice_surplus_after_cultivation = yearly_rice_supply - rice_cost_cultivation
    rice_gap = yearly_rice_supply - total_yearly_rice_demand
    qi_gap = yearly_qi_supply - total_yearly_qi_demand

    # ---- 输出 ----
    summary = [
        {"key": "total_population", "value": total_pop, "unit": "人", "desc": "世界总人口"},
        {"key": "territory_cells", "value": territory_cells, "unit": "格", "desc": "领地总格数"},
        {"key": "yearly_rice_supply", "value": round(yearly_rice_supply, 0), "unit": "仙稻/年", "desc": "年仙稻产出（领地+资源点）"},
        {"key": "yearly_rice_supply_territory", "value": round(yearly_rice_supply_territory, 0), "unit": "仙稻/年", "desc": "其中领地"},
        {"key": "yearly_rice_supply_nodes", "value": round(yearly_rice_supply_nodes, 0), "unit": "仙稻/年", "desc": "其中野外资源点（含采集率）"},
        {"key": "yearly_qi_supply", "value": round(yearly_qi_supply, 0), "unit": "仙炁/年", "desc": "年仙炁产出"},
        {"key": "yearly_qi_supply_nodes", "value": round(yearly_qi_supply_nodes, 0), "unit": "仙炁/年", "desc": "其中野外资源点"},
        {"key": "yearly_rice_demand", "value": round(total_yearly_rice_demand, 0), "unit": "仙稻/年", "desc": "年仙稻需求（修炼口粮）"},
        {"key": "yearly_qi_demand", "value": round(total_yearly_qi_demand, 0), "unit": "仙炁/年", "desc": "年仙炁需求（小节点+大境界突破）"},
        {"key": "rice_gap", "value": round(rice_gap, 0), "unit": "仙稻/年", "desc": "仙稻供需缺口（+盈余/-缺口）"},
        {"key": "qi_gap", "value": round(qi_gap, 0), "unit": "仙炁/年", "desc": "仙炁供需缺口"},
        {"key": "sect_pool_rice_income", "value": round(sect_pool_rice_income, 0), "unit": "仙稻/年", "desc": "宗门池收入（领地）"},
        {"key": "sect_pool_rice_expense", "value": round(sect_pool_rice_expense, 0), "unit": "仙稻/年", "desc": "宗门池支出（工资+任务报酬+扩地）"},
        {"key": "sect_pool_rice_balance", "value": round(sect_pool_rice_balance, 0), "unit": "仙稻/年", "desc": "宗门池结余（<0欠薪）"},
        {"key": "salary_rice_per_year", "value": round(salary_rice_per_year, 0), "unit": "仙稻/年", "desc": "工资（转移支付给弟子）"},
        {"key": "task_reward_rice_per_year", "value": round(task_reward_rice_per_year, 0), "unit": "仙稻/年", "desc": "任务报酬（转移支付）"},
        {"key": "expansion_cost_per_year", "value": round(expansion_cost_per_year, 0), "unit": "仙稻/年", "desc": "扩地建设费（一次性，年化）"},
        {"key": "wage_shortfall", "value": 1 if wage_shortfall else 0, "unit": "", "desc": "宗门池是否欠薪"},
        {"key": "token_issue_per_year", "value": round(token_issue_per_year, 0), "unit": "点券/年", "desc": "点券发行（任务奖励）"},
        {"key": "token_redemption_per_year", "value": round(token_redemption_per_year, 0), "unit": "点券/年", "desc": "点券回笼（商店购买消耗）"},
        {"key": "token_net", "value": round(token_net, 0), "unit": "点券/年", "desc": "点券净增（+通胀/-通缩）"},
        {"key": "pop_base", "value": base_pop, "unit": "人", "desc": "世界基准人口"},
        {"key": "pop_30y", "value": pop_final, "unit": "人", "desc": "30年模拟后人口"},
        {"key": "pop_drift", "value": round(pop_drift, 1), "unit": "人", "desc": "30年人口漂移"},
        {"key": "pop_stable", "value": 1 if pop_stable else 0, "unit": "", "desc": "人口是否±10%内稳定"},
        {"key": "yearly_cultivate_total", "value": round(yearly_cultivate_total, 0), "unit": "次/年", "desc": "世界年修炼总次数"},
        {"key": "yearly_progress_output", "value": round(yearly_progress_output, 0), "unit": "修为/年", "desc": "世界年修为总产出"},
        {"key": "growth_supply_per_person", "value": round(growth_supply_per_person, 0), "unit": "修为/人/年", "desc": "人均年修为供给"},
        {"key": "growth_need_per_person", "value": round(growth_need_per_person, 0), "unit": "修为/人/年", "desc": "120年锚点人均需求"},
        {"key": "growth_check", "value": 1 if growth_check else 0, "unit": "", "desc": "成长校验(供给≥需求)"},
        {"key": "rice_cost_cultivation", "value": round(rice_cost_cultivation, 0), "unit": "仙稻/年", "desc": "修炼口粮消耗"},
        {"key": "rice_surplus_after_cultivation", "value": round(rice_surplus_after_cultivation, 0), "unit": "仙稻/年", "desc": "扣除修炼口粮后仙稻盈余"},
        {"key": "scatter_cultivate_count", "value": round(scatter_cultivate_count, 1), "unit": "次/年", "desc": "散修年修炼次数"},
        {"key": "scatter_gather_count", "value": round(scatter_gather_count, 1), "unit": "次/年", "desc": "散修年采集次数（含移动）"},
        {"key": "org_cultivate_count", "value": round(org_cultivate_count, 1), "unit": "次/年", "desc": "宗门弟子年修炼次数"},
        {"key": "gather_days_incl", "value": round(gather_days_incl, 0), "unit": "天/次", "desc": "采集含移动总耗时"},
        {"key": "rich_count", "value": rich_count, "unit": "人", "desc": "资源丰富人数"},
        {"key": "enough_count", "value": enough_count, "unit": "人", "desc": "刚好够用人数"},
        {"key": "scarce_count", "value": scarce_count, "unit": "人", "desc": "不够用人数"},
    ]
    with open(OUTPUT / "summary.csv", "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["key", "value", "unit", "desc"])
        w.writeheader()
        w.writerows(summary)

    with open(OUTPUT / "realm_table.csv", "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["rank", "realm", "population", "substage_requirements", "realm_break_progress",
                                          "fail_rate", "expected_total_progress", "years_to_full",
                                          "yearly_rice_cost_per_person", "substage_qi_costs", "realm_break_qi_cost"])
        w.writeheader()
        w.writerows(realm_rows)

    with open(OUTPUT / "growth_table.csv", "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["rank", "realm", "years", "break_years", "cultivate_years", "expected_progress", "speed_per_year", "speed_per_90d", "book_mastery_years", "book_gate_headroom_years", "book_gate_status"])
        w.writeheader()
        w.writerows(growth_rows)

    with open(OUTPUT / "knowledge_table.csv", "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["tier_from", "tier_to", "research_count", "tier_days", "cumulative_days", "per_research_gain"])
        w.writeheader()
        w.writerows(knowledge_rows)

    with open(OUTPUT / "node_table.csv", "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["tier", "node_count", "gather_rate", "capacity", "yearly_rice", "yearly_qi"])
        w.writeheader()
        w.writerows(node_details)

    with open(OUTPUT / "tier_table.csv", "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["org", "realm_rank", "tier_id", "gather_type", "count", "income", "cost", "ratio", "state"])
        w.writeheader()
        w.writerows(tier_detail)

    # data.js
    js = "const MODEL_DATA = {\n"
    js += "  summary: [\n"
    for row in summary:
        js += "    {key:%r, value:%r, unit:%r, desc:%r},\n" % (row["key"], row["value"], row["unit"], row["desc"])
    js += "  ],\n"
    js += "  realms: [\n"
    for row in realm_rows:
        js += "    {rank:%r, realm:%r, population:%r, substage_requirements:%r, realm_break_progress:%r, fail_rate:%r, expected_total_progress:%r, years_to_full:%r, yearly_rice_cost_per_person:%r, substage_qi_costs:%r, realm_break_qi_cost:%r},\n" % (
            row["rank"], row["realm"], row["population"], row["substage_requirements"], row["realm_break_progress"],
            row["fail_rate"], row["expected_total_progress"], row["years_to_full"], row["yearly_rice_cost_per_person"],
            row["substage_qi_costs"], row["realm_break_qi_cost"])
    js += "  ],\n"
    js += "  nodes: [\n"
    for row in node_details:
        js += "    {tier:%r, node_count:%r, gather_rate:%r, capacity:%r, yearly_rice:%r, yearly_qi:%r},\n" % (
            row["tier"], row["node_count"], row["gather_rate"], row["capacity"], row["yearly_rice"], row["yearly_qi"])
    js += "  ],\n"
    js += "  tiers: [\n"
    for row in tier_detail:
        js += "    {org:%r, realm_rank:%r, tier_id:%r, gather_type:%r, count:%r, income:%r, cost:%r, ratio:%r, state:%r},\n" % (
            row["org"], row["realm_rank"], row["tier_id"], row["gather_type"], row["count"], row["income"], row["cost"], row["ratio"], row["state"])
    js += "  ],\n"
    js += "  growth: [\n"
    for row in growth_rows:
        js += "    {rank:%r, realm:%r, years:%r, break_years:%r, cultivate_years:%r, expected_progress:%r, speed_per_year:%r, speed_per_90d:%r, book_mastery_years:%r, book_gate_headroom_years:%r, book_gate_status:%r},\n" % (
            row["rank"], row["realm"], row["years"], row["break_years"], row["cultivate_years"], row["expected_progress"], row["speed_per_year"], row["speed_per_90d"], row["book_mastery_years"], row["book_gate_headroom_years"], row["book_gate_status"])
    js += "  ],\n"
    js += "  knowledge: [\n"
    for row in knowledge_rows:
        js += "    {tier_from:%r, tier_to:%r, research_count:%r, tier_days:%r, cumulative_days:%r, per_research_gain:%r},\n" % (
            row["tier_from"], row["tier_to"], row["research_count"], row["tier_days"], row["cumulative_days"], row["per_research_gain"])
    js += "  ],\n"
    js += "  cultivation_materials: " + json.dumps(cultivation_supply["materials"], ensure_ascii=False) + ",\n"
    js += "  cultivation_books: " + json.dumps(cultivation_supply["books"], ensure_ascii=False) + ",\n"
    js += "  cultivation_source_fit: " + json.dumps(cultivation_supply["source_fit"], ensure_ascii=False) + ",\n"
    js += "  cultivation_path_lock_fit: " + json.dumps(cultivation_supply["path_lock_fit"], ensure_ascii=False) + ",\n"
    js += "  cultivation_supply_checks: " + json.dumps(cultivation_supply["checks"], ensure_ascii=False) + ",\n"
    js += "  cultivation_opportunities: " + json.dumps({
        "resource_point": cultivation_supply["resource_opportunities"],
        "challenge_point": cultivation_supply["challenge_opportunities"],
    }, ensure_ascii=False) + ",\n"
    js += "  cultivation_world_distribution: " + json.dumps(cultivation_supply["world_distribution"], ensure_ascii=False) + ",\n"
    js += "};\n"
    with open(OUTPUT / "data.js", "w", encoding="utf-8") as f:
        f.write(js)

    # 打印摘要
    print("=== 经济数值模型（第三版：含宗门转移支付）===")
    print(f"人口: {total_pop}  领地: {territory_cells}格")
    print(f"仙稻: 产出{yearly_rice_supply:.0f}/年 (领地{yearly_rice_supply_territory:.0f}+资源点{yearly_rice_supply_nodes:.0f}) vs 需求{total_yearly_rice_demand:.0f}/年 -> 缺口{rice_gap:+.0f}")
    print(f"仙炁: 产出{yearly_qi_supply:.0f}/年 (领地{yearly_qi_supply_territory:.0f}+资源点{yearly_qi_supply_nodes:.0f}) vs 需求{total_yearly_qi_demand:.0f}/年 -> 缺口{qi_gap:+.0f}")
    print("境界明细（含小节点）:")
    for r in realm_rows:
        print(f"  {r['realm']} x{r['population']} 小节点{r['substage_requirements']} 大境{r['realm_break_progress']:.0f} 失败率{r['fail_rate']:.0f}% 攒满{r['years_to_full']}年")
    print("成长时间线（120年锚点 = 胎息+练气+筑基）:")
    for g in growth_rows:
        print(f"  {g['realm']} {g['years']}年 (突破{g['break_years']}年+修炼{g['cultivate_years']}年) 期望修为{g['expected_progress']:.0f} → 速度{g['speed_per_year']:.0f}/年 ({g['speed_per_90d']:.0f}/90天)，功法掌握约{g['book_mastery_years']:.2f}年，余量{g['book_gate_headroom_years']:.2f}年")
    print("资源点明细:")
    for nd in node_details:
        print(f"  {nd['tier']}级 x{nd['node_count']} 采集率{nd['gather_rate']:.0%} 年产出稻{nd['yearly_rice']:.0f}/炁{nd['yearly_qi']:.0f}")
    print("宗门层转移支付:")
    print(f"  宗门池: 收入{sect_pool_rice_income:.0f} vs 支出{sect_pool_rice_expense:.0f} (工资{salary_rice_per_year:.0f}+任务报酬{task_reward_rice_per_year:.0f}+扩地{expansion_cost_per_year:.0f}) -> 结余{sect_pool_rice_balance:+.0f} {'【欠薪!】' if wage_shortfall else ''}")
    print(f"  转移给弟子: 工资+报酬 {personal_rice_from_sect:.0f}/年")
    print("点券经济:")
    print(f"  发行{token_issue_per_year:.0f}/年 vs 回笼{token_redemption_per_year:.0f}/年 -> 净{token_net:+.0f}/年")
    print("人口循环:")
    print(f"  基准{base_pop:.0f}人 -> 30年模拟 {pop_final:.0f}人 (漂移{pop_drift:+.1f}) {'稳定' if pop_stable else '【不稳定!】'}")
    print(f"  历史: {' -> '.join(str(h) for h in pop_history)}")
    print("行为时间分配（散修三等分）:")
    print(f"  修炼{scatter_cultivate_days:.0f}天/年 -> {scatter_cultivate_count:.1f}次修炼/年")
    print(f"  资源{scatter_resource_days:.0f}天/年 -> 采集含移动{gather_days_incl:.0f}天/次 -> {scatter_gather_count:.1f}次/年")
    print(f"  人际/对抗{scatter_social_days:.0f}天/年")
    print(f"  宗门弟子: 修炼{org_cultivate_days:.0f}天/年 -> {org_cultivate_count:.1f}次/年 (任务置换后)")
    print("知识经济（知识点升级）:")
    for k in knowledge_rows:
        print(f"  档{k['tier_from']}->{k['tier_to']}: {k['research_count']}次({k['tier_days']}天) 单次+{k['per_research_gain']}% 累计{k['cumulative_days']}天")
    print(f"  总: {total_research}次 纯投入{knowledge_full_days:.0f}天; 一年投入研究{research_per_year:.0f}次(60天) -> 日历{knowledge_full_days/60:.1f}年升满1个知识点")
    print("总装校验:")
    print(f"  年修炼{yearly_cultivate_total:.0f}次 -> 年修为产出{yearly_progress_output:.0f} (人均{growth_supply_per_person:.0f}/年 vs 需求{growth_need_per_person:.0f}/年) {'OK' if growth_check else '【修炼不足!】'}")
    print(f"  修炼口粮{rice_cost_cultivation:.0f}/年 -> 扣后仙稻盈余{rice_surplus_after_cultivation:+.0f}/年")
    print(f"  仙炁: 产出{yearly_qi_supply:.0f} vs 消耗{total_yearly_qi_demand:.0f} -> {'OK' if yearly_qi_supply >= total_yearly_qi_demand else '【仙炁不足!】'}")
    print(f"  宗门池: 结余{sect_pool_rice_balance:+.0f} {'OK' if not wage_shortfall else '【欠薪!】'}")
    print(f"  人口: 30年漂移{pop_drift:+.1f} {'OK' if pop_stable else '【不稳定!】'}")
    print("阶层分布:")
    print(f"  丰富{rich_count} / 够用{enough_count} / 不够用{scarce_count} (靶子: {cons['target_distribution_rich']:.0f}%/{cons['target_distribution_enough']:.0f}%/{cons['target_distribution_scarce']:.0f}%)")
    print(f"  人均修炼消耗{avg_rice_cost:.0f}/年 · 资源点人均份额{node_share_per_person:.0f}/年")
    print("修炼突破物品与功法书持续投放:")
    for row in cultivation_supply["materials"]:
        print(f"  {row['display_name']} {row['material_class']}: 需求{row['yearly_demand']:.4f}/年 -> 供给{row['target_yearly_supply']:.4f}/年 ({row['coverage_ratio']:.2f}x)")
    for row in cultivation_supply["books"]:
        access = "基础修习书（不属于突破阶段池）" if row["expected_access_years"] == "" else f"凑齐4本约{row['expected_access_years']:.2f}年"
        print(f"  {row['display_name']}: {row['book_type_count']}种, 新增{row['annual_new_books']:.4f}本/年, {access}")
    print(f"  最高独立投放概率: {cultivation_supply['max_drop_probability']:.2%}")
    print(f"  自动验算: {'PASS' if cultivation_supply['all_pass'] else 'FAIL'} ({sum(1 for r in cultivation_supply['checks'] if r['status'] == 'PASS')}/{len(cultivation_supply['checks'])})")
    if not cultivation_supply["all_pass"]:
        raise RuntimeError("修炼突破物品与功法书投放模型验算失败；详见 cultivation_supply_checks.csv")
    print(f"  组织弟子工资{salary_per_org_member:.0f}/年 + 任务{task_per_org_member:.0f}/年")
    print(f"输出: {OUTPUT}")


if __name__ == "__main__":
    main()
