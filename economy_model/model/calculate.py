#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
经济数值模型 —— 主计算脚本（第一版：先搭推理链，粗数值）
推理链：人口画像 → 期望分布靶子 → 各阶层攒满时间 → 资源需求 → 产出核算 → 供需缺口

用法：python calculate.py
输出：output/*.csv（供网页呈现）
"""
import csv
import os
from pathlib import Path

BASE = Path(__file__).resolve().parent.parent  # economy_model/
CONFIG = BASE / "config"
OUTPUT = BASE / "output"

MONTHS_PER_YEAR = 12
DAYS_PER_MONTH = 30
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


def load_realms():
    return load_csv("realm_progression.csv")


def load_production():
    return load_csv("territory_production.csv")


def realm_share_by_rank():
    """当前已知境界分布（演化加速后的建局假设，先粗配）：
    胎息40% / 练气30% / 筑基20% / 紫府10%（待校准）
    """
    return {0: 0.40, 1: 0.30, 2: 0.20, 3: 0.10}


def main():
    os.makedirs(OUTPUT, exist_ok=True)
    pop_rows, total_pop, territory_cells = load_population()
    realms = load_realms()
    production = load_production()
    cons = load_consumption()

    # ---- 第一步：人口画像 ----
    share = realm_share_by_rank()
    realm_pop = {int(r["rank"]): int(total_pop * share.get(int(r["rank"]), 0.1)) for r in realms}
    # 修正余数到胎息
    allocated = sum(realm_pop.values())
    realm_pop[0] += total_pop - allocated

    # ---- 第二步：目标分布靶子 ----
    target = {
        "rich": cons["target_distribution_rich"] / 100.0,
        "enough": cons["target_distribution_enough"] / 100.0,
        "scarce": cons["target_distribution_scarce"] / 100.0,
    }

    # ---- 第三步：各阶层攒满时间（粗算）----
    progress_gain = cons["cultivation_progress_gain"]
    cultivation_days = cons["cultivation_days"]
    rice_per_cultivation = cons["rice_per_cultivation"]
    # 修炼间隔：含移动/其他行为的占用，假设有效修炼占 60% 时间
    effective_ratio = 0.60
    yearly_cultivations = (DAYS_PER_YEAR / cultivation_days) * effective_ratio
    yearly_progress = yearly_cultivations * progress_gain
    yearly_rice_cost = yearly_cultivations * rice_per_cultivation

    # 各阶层攒满时间（年）= 修为上限(10000) / 年修炼进度
    realm_rows = []
    for r in realms:
        rank = int(r["rank"])
        n = realm_pop.get(rank, 0)
        cap = float(r["progress_cap"])
        # 建局已有初始修为，剩余需要修炼的量
        initial = float(r["initial_progress"])
        years_to_cap = (cap - initial) / yearly_progress if yearly_progress > 0 else 999
        realm_rows.append({
            "rank": rank,
            "realm": r["display_name"],
            "population": n,
            "initial_progress": initial,
            "years_to_cap": round(years_to_cap, 1),
            "yearly_rice_cost_per_person": round(yearly_rice_cost, 0),
        })

    # ---- 第四步：世界资源需求 ----
    total_yearly_rice_demand = sum(r["population"] * r["yearly_rice_cost_per_person"] for r in realm_rows)
    # 突破仙炁需求：各阶层突破次数 ≈ 人口/境界寿元（粗）
    total_yearly_qi_demand = 0
    for r in realm_rows:
        rank = r["rank"]
        if rank == 0:
            continue
        qi_cost = float(realms[rank]["breakthrough_qi_cost"])
        # 假设每 20 年突破一次（粗）
        total_yearly_qi_demand += r["population"] * qi_cost / 20.0

    # ---- 第五步：产出核算 ----
    # 领地：假设 12 格，丰度分布 poor/normal/rich = 30%/50%/20%
    tier_dist = {"poor": 0.30, "normal": 0.50, "rich": 0.20}
    yearly_rice_supply = 0
    yearly_qi_supply = 0
    for p in production:
        tier = p["abundance_tier"]
        share_t = tier_dist.get(tier, 0)
        yearly_rice_supply += territory_cells * share_t * float(p["rice_per_month"]) * MONTHS_PER_YEAR
        yearly_qi_supply += territory_cells * share_t * float(p["qi_per_month"]) * MONTHS_PER_YEAR

    # 资源点补充（粗）：假设每季度补充 2 个资源点，每个平均采 3 次
    nodes_per_year = 8
    gathers_per_node = 3
    yearly_rice_supply += nodes_per_year * gathers_per_node * cons["resource_node_gather_rice"]
    yearly_qi_supply += nodes_per_year * gathers_per_node * cons["resource_node_gather_qi"]

    # ---- 第六步：供需缺口 ----
    rice_gap = yearly_rice_supply - total_yearly_rice_demand
    qi_gap = yearly_qi_supply - total_yearly_qi_demand

    # ---- 输出：summary.csv ----
    summary = [
        {"key": "total_population", "value": total_pop, "unit": "人", "desc": "世界总人口"},
        {"key": "territory_cells", "value": territory_cells, "unit": "格", "desc": "领地总格数"},
        {"key": "yearly_rice_supply", "value": round(yearly_rice_supply, 0), "unit": "仙稻/年", "desc": "年仙稻产出（领地+资源点）"},
        {"key": "yearly_qi_supply", "value": round(yearly_qi_supply, 0), "unit": "仙炁/年", "desc": "年仙炁产出"},
        {"key": "yearly_rice_demand", "value": round(total_yearly_rice_demand, 0), "unit": "仙稻/年", "desc": "年仙稻需求（修炼口粮）"},
        {"key": "yearly_qi_demand", "value": round(total_yearly_qi_demand, 0), "unit": "仙炁/年", "desc": "年仙炁需求（突破耗材）"},
        {"key": "rice_gap", "value": round(rice_gap, 0), "unit": "仙稻/年", "desc": "仙稻供需缺口（+盈余/-缺口）"},
        {"key": "qi_gap", "value": round(qi_gap, 0), "unit": "仙炁/年", "desc": "仙炁供需缺口"},
        {"key": "target_rich_ratio", "value": target["rich"], "unit": "", "desc": "期望丰富比例"},
        {"key": "target_enough_ratio", "value": target["enough"], "unit": "", "desc": "期望够用比例"},
        {"key": "target_scarce_ratio", "value": target["scarce"], "unit": "", "desc": "期望不够用比例"},
    ]
    with open(OUTPUT / "summary.csv", "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["key", "value", "unit", "desc"])
        w.writeheader()
        w.writerows(summary)

    with open(OUTPUT / "realm_table.csv", "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["rank", "realm", "population", "initial_progress", "years_to_cap", "yearly_rice_cost_per_person"])
        w.writeheader()
        w.writerows(realm_rows)

    # ---- 输出：data.js（网页内嵌数据，避免 CORS）----
    js = "const MODEL_DATA = {\n"
    js += "  generated_at: %r,\n" % "2026-07-31"
    js += "  summary: [\n"
    for row in summary:
        js += "    {key:%r, value:%r, unit:%r, desc:%r},\n" % (row["key"], row["value"], row["unit"], row["desc"])
    js += "  ],\n"
    js += "  realms: [\n"
    for row in realm_rows:
        js += "    {rank:%r, realm:%r, population:%r, initial_progress:%r, years_to_cap:%r, yearly_rice_cost_per_person:%r},\n" % (
            row["rank"], row["realm"], row["population"], row["initial_progress"], row["years_to_cap"], row["yearly_rice_cost_per_person"])
    js += "  ],\n"
    js += "};\n"
    with open(OUTPUT / "data.js", "w", encoding="utf-8") as f:
        f.write(js)

    # 打印摘要
    print("=== 经济数值模型（第一版）===")
    print(f"人口: {total_pop}  领地: {territory_cells}格")
    print(f"仙稻: 产出{yearly_rice_supply:.0f}/年 vs 需求{total_yearly_rice_demand:.0f}/年 -> 缺口{rice_gap:+.0f}")
    print(f"仙炁: 产出{yearly_qi_supply:.0f}/年 vs 需求{total_yearly_qi_demand:.0f}/年 -> 缺口{qi_gap:+.0f}")
    print("境界明细:")
    for r in realm_rows:
        print(f"  {r['realm']} x{r['population']} 攒满{r['years_to_cap']}年 人均口粮{r['yearly_rice_cost_per_person']:.0f}/年")
    print(f"输出: {OUTPUT}")


if __name__ == "__main__":
    main()
