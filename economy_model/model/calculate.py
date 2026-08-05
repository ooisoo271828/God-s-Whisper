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
import os
from pathlib import Path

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
    return {r["parameter"]: float(r["value"]) for r in rows}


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
    node_counts = {"A": 3, "B": 6, "C": 12}  # 待校准（随地图/人口调整）
    # 每个节点每季度能被采集的次数（采光前），采集率 = 实际被采比例
    yearly_rice_supply_nodes = 0
    yearly_qi_supply_nodes = 0
    node_details = []
    for nd in nodes:
        tier = nd["node_tier"]
        count = node_counts.get(tier, 1)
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

    # ---- 第六步：供需缺口 ----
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

    with open(OUTPUT / "node_table.csv", "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["tier", "node_count", "gather_rate", "capacity", "yearly_rice", "yearly_qi"])
        w.writeheader()
        w.writerows(node_details)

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
    js += "};\n"
    with open(OUTPUT / "data.js", "w", encoding="utf-8") as f:
        f.write(js)

    # 打印摘要
    print("=== 经济数值模型（第二版）===")
    print(f"人口: {total_pop}  领地: {territory_cells}格")
    print(f"仙稻: 产出{yearly_rice_supply:.0f}/年 (领地{yearly_rice_supply_territory:.0f}+资源点{yearly_rice_supply_nodes:.0f}) vs 需求{total_yearly_rice_demand:.0f}/年 -> 缺口{rice_gap:+.0f}")
    print(f"仙炁: 产出{yearly_qi_supply:.0f}/年 (领地{yearly_qi_supply_territory:.0f}+资源点{yearly_qi_supply_nodes:.0f}) vs 需求{total_yearly_qi_demand:.0f}/年 -> 缺口{qi_gap:+.0f}")
    print("境界明细（含小节点）:")
    for r in realm_rows:
        print(f"  {r['realm']} x{r['population']} 小节点{r['substage_requirements']} 大境{r['realm_break_progress']:.0f} 失败率{r['fail_rate']:.0f}% 攒满{r['years_to_full']}年")
    print("资源点明细:")
    for nd in node_details:
        print(f"  {nd['tier']}级 x{nd['node_count']} 采集率{nd['gather_rate']:.0%} 年产出稻{nd['yearly_rice']:.0f}/炁{nd['yearly_qi']:.0f}")
    print(f"输出: {OUTPUT}")


if __name__ == "__main__":
    main()
