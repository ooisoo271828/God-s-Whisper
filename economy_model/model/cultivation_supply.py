#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""修炼突破物品与功法书的长期投放拟合。

这里的书籍口径必须和运行时一致：突破使用“当前境界”的书库，而不是
“目标境界”的书库。一个阶段的书可以无限继续研读；4 本只是突破资格线。
"""

import csv
from collections import Counter, defaultdict


def _read(path):
    with open(path, encoding="utf-8") as f:
        return list(csv.DictReader(f))


def _write(path, rows, fields):
    with open(path, "w", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)


def build(base, output):
    config = base / "config"
    repo = base.parent
    minor = _read(repo / "data/design/minor_breakthrough_materials.csv")
    major = _read(repo / "data/design/major_breakthrough_materials.csv")
    recipes = _read(repo / "data/design/major_breakthrough_recipes.csv")
    books = _read(repo / "data/design/technique_books_design.csv")
    pools = _read(repo / "data/tables/stage_book_pool_entries.csv")
    realms = _read(repo / "data/tables/realms.csv")
    techniques = _read(repo / "data/tables/technique_definitions.csv")
    book_map = _read(repo / "data/generated/batch2/book_id_map.csv")
    supply_config = {r["supply_id"]: r for r in _read(config / "cultivation_supply.csv")}
    resource_points = {r["node_tier"]: r for r in _read(config / "resource_nodes.csv")}
    challenge_points = {r["point_tier"]: r for r in _read(config / "challenge_points.csv")}

    promotion_stages = ("to_qi", "to_foundation", "to_zifu")
    book_stages = (
        "to_qi",
        "terminal_qi_books",
        "to_foundation",
        "terminal_foundation_books",
        "to_zifu",
        "terminal_zifu_books",
    )
    stage_by_minor_rank = {1: "to_qi", 2: "to_foundation", 3: "to_zifu"}
    stage_by_target_rank = {2: "to_qi", 3: "to_foundation", 4: "to_zifu"}
    stage_by_book_rank = {
        1: "to_qi",
        2: "to_foundation",
        3: "to_zifu",
        4: "terminal_zifu_books",
    }
    realm_to_stage = {
        "realm_qi_refining": "to_qi",
        "realm_foundation": "to_foundation",
        "realm_zifu": "to_zifu",
    }
    realm_rank_by_id = {r["realm_id"]: int(r["rank"]) for r in realms}
    technique_by_id = {r["technique_id"]: r for r in techniques}
    book_by_id = {r["book_id"]: r for r in books}
    book_map_by_item = {r["book_item_id"]: r for r in book_map}

    minor_counts = Counter(stage_by_minor_rank[int(r["realm_rank"])] for r in minor)
    recipe_groups = defaultdict(list)
    for row in recipes:
        recipe_groups[stage_by_target_rank[int(row["target_realm_rank"])]].append(row)

    # 正式书库总量按“书所属当前境界”统计；突破池则按实际池内去重书种统计。
    book_ids_by_stage = defaultdict(set)
    for row in books:
        book_ids_by_stage[stage_by_book_rank[int(row["realm_rank"])]].add(row["book_id"])
    pool_groups = defaultdict(list)
    pool_entries_by_id = defaultdict(list)
    pool_book_ids_by_stage = defaultdict(set)
    pool_rank_errors = []
    for row in pools:
        target_stage = realm_to_stage.get(row["target_realm_id"])
        pool_groups[target_stage].append(row)
        pool_entries_by_id[row["pool_id"]].append(row)
        mapped = book_map_by_item.get(row["book_item_id"])
        technique = technique_by_id.get(row["technique_id"])
        target_rank = realm_rank_by_id.get(row["target_realm_id"])
        if mapped is None or mapped["source_book_id"] not in book_by_id:
            pool_rank_errors.append(f"missing_book_map:{row['book_item_id']}")
            continue
        source_book = book_by_id[mapped["source_book_id"]]
        source_rank = int(source_book["realm_rank"])
        if target_rank is None or source_rank != target_rank - 1:
            pool_rank_errors.append(f"book_rank:{row['pool_id']}:{source_rank}!={target_rank}-1")
        if technique is None:
            pool_rank_errors.append(f"missing_technique:{row['technique_id']}")
        elif realm_rank_by_id.get(technique["realm_id"]) != source_rank:
            pool_rank_errors.append(
                f"technique_rank:{row['technique_id']}:{realm_rank_by_id.get(technique['realm_id'])}!={source_rank}"
            )
        pool_book_ids_by_stage[target_stage].add(mapped["source_book_id"])

    terminal_book_ids_by_stage = {
        "terminal_qi_books": book_ids_by_stage["to_foundation"] - pool_book_ids_by_stage["to_foundation"],
        "terminal_foundation_books": book_ids_by_stage["to_zifu"] - pool_book_ids_by_stage["to_zifu"],
        "terminal_zifu_books": book_ids_by_stage["terminal_zifu_books"],
    }
    stage_book_ids = {
        "to_qi": book_ids_by_stage["to_qi"],
        "to_foundation": pool_book_ids_by_stage["to_foundation"],
        "to_zifu": pool_book_ids_by_stage["to_zifu"],
        **terminal_book_ids_by_stage,
    }

    resource_opportunities = {}
    challenge_opportunities = {}
    resource_counts = {}
    challenge_counts = {}
    for tier, row in resource_points.items():
        resource_counts[tier] = int(row["node_count"])
        resource_opportunities[tier] = (
            int(row["node_count"]) * int(row["gather_capacity"])
            * float(row["gather_rate_assumed"]) * 52.0 / float(row["respawn_weeks"])
        )
    for tier, row in challenge_points.items():
        challenge_counts[tier] = int(row["point_count"])
        challenge_opportunities[tier] = (
            int(row["point_count"]) * float(row["completion_rate"])
            * 52.0 / float(row["refresh_weeks"])
        )

    material_rows = []
    book_rows = []
    fit_rows = []
    path_lock_rows = []
    checks = []

    def check(check_id, ok, actual, expected, detail):
        checks.append({
            "check_id": check_id,
            "status": "PASS" if ok else "FAIL",
            "actual": actual,
            "expected": expected,
            "detail": detail,
        })

    check("minor_total", len(minor) == 12, len(minor), 12, "正式小阶段材料总数")
    check("minor_distribution", [minor_counts[s] for s in promotion_stages] == [6, 4, 2],
          "/".join(str(minor_counts[s]) for s in promotion_stages), "6/4/2", "升练气/筑基/紫府材料种数")
    check("major_total", len(major) == 32, len(major), 32, "正式大境界材料总库")
    check("recipe_entries", len(recipes) == 42, len(recipes), 42, "正式大境界配方项")
    check("book_total", len(books) == 124, len(books), 124, "批次2新增实体书种数")
    formal_distribution = [len(book_ids_by_stage[s]) for s in ("to_qi", "to_foundation", "to_zifu", "terminal_zifu_books")]
    check("book_distribution", formal_distribution == [40, 40, 28, 16],
          "/".join(str(v) for v in formal_distribution), "40/40/28/16", "胎息/练气/筑基/紫府书种数")
    unique_pool_ids = set(pool_entries_by_id)
    check("stage_pools", len(unique_pool_ids) == 12 and len(pools) == 120,
          f"{len(unique_pool_ids)} pools/{len(pools)} entries", "12 pools/120 entries", "每池10本")
    pool_sizes = Counter(r["pool_id"] for r in pools)
    check("stage_pool_shape", all(size == 10 for size in pool_sizes.values()),
          "/".join(str(size) for size in sorted(pool_sizes.values())), "12 pools x 10", "每个阶段池必须恰好10项")
    check("current_stage_pool_semantics", not pool_rank_errors,
          "PASS" if not pool_rank_errors else ";".join(pool_rank_errors[:3]),
          "target realm rank = book realm rank + 1", "阶段池只使用当前境界功法")
    unique_breakthrough_books = set().union(*(pool_book_ids_by_stage[s] for s in promotion_stages))
    unique_books_by_stage = [len(pool_book_ids_by_stage[s]) for s in promotion_stages]
    check("breakthrough_book_closure", len(unique_breakthrough_books) == 84 and unique_books_by_stage == [40, 28, 16],
          f"{len(unique_breakthrough_books)} total/" + "/".join(str(v) for v in unique_books_by_stage),
          "84 total/40/28/16", "突破阶段池去重书籍闭合")
    terminal_counts = [len(terminal_book_ids_by_stage[s]) for s in ("terminal_qi_books", "terminal_foundation_books", "terminal_zifu_books")]
    check("book_library_closure", terminal_counts == [12, 12, 16],
          "/".join(str(v) for v in terminal_counts), "12/12/16", "未进入后续过渡池的正式书仍纳入持续投放")
    challenge_total = sum(challenge_counts.values())
    map_cells = 64
    cells_per_challenge = map_cells / challenge_total
    check("challenge_distribution", [challenge_counts[t] for t in ("A", "B", "C")] == [3, 6, 12],
          "/".join(str(challenge_counts[t]) for t in ("A", "B", "C")), "3/6/12", "A/B/C挑战点数量")
    check("challenge_world_density", challenge_total == 21 and cells_per_challenge <= 4.0,
          f"{challenge_total} points/{cells_per_challenge:.2f} cells", "21 points/<=4 cells", "8×8世界挑战点空间密度")

    # 材料：三档成功晋升流量按 30 年锚点折算到年，不把累计量误当年流量。
    for stage_id in promotion_stages:
        cfg = supply_config[stage_id]
        tier = cfg["node_tier"]
        promotions_per_year = float(cfg["successful_promotions_per_30y"]) / 30.0
        resource_attempts = resource_opportunities[tier]
        challenge_attempts = challenge_opportunities[tier]
        minor_demand = promotions_per_year * 3.0 / float(cfg["substage_success_rate"])
        minor_supply = minor_demand * float(cfg["minor_supply_buffer"])
        group = recipe_groups[stage_id]
        path_count = len({r["path_id"] for r in group})
        recipe_units = len(group) / path_count
        unique_major_types = len({r["material_code"] for r in group})
        major_demand = promotions_per_year * recipe_units / float(cfg["realm_success_rate"])
        major_supply = major_demand * float(cfg["major_supply_buffer"])

        for category, type_count, demand, target, resource_share in (
            ("minor", minor_counts[stage_id], minor_demand, minor_supply, float(cfg["minor_resource_share"])),
            ("major", unique_major_types, major_demand, major_supply, float(cfg["major_resource_share"])),
        ):
            coverage = target / demand if demand else 0.0
            material_rows.append({
                "stage_id": stage_id, "display_name": cfg["display_name"], "node_tier": tier,
                "material_class": category, "material_type_count": type_count,
                "successful_promotions_per_year": round(promotions_per_year, 4),
                "yearly_demand": round(demand, 4), "target_yearly_supply": round(target, 4),
                "coverage_ratio": round(coverage, 4), "resource_share": resource_share,
                "challenge_share": round(1.0 - resource_share, 4),
            })
            for source, opportunities, share in (
                ("resource_point", resource_attempts, resource_share),
                ("challenge_point", challenge_attempts, 1.0 - resource_share),
            ):
                source_supply = target * share
                probability = source_supply / opportunities
                fit_rows.append({
                    "stage_id": stage_id, "display_name": cfg["display_name"], "node_tier": tier,
                    "item_class": category, "source_type": source,
                    "yearly_opportunities": round(opportunities, 4),
                    "target_yearly_supply": round(source_supply, 4),
                    "drop_probability": round(probability, 6),
                    "drop_percent": round(probability * 100.0, 2),
                    "status": "PASS" if probability <= 0.35 else "FAIL",
                })

    # 书籍：正式总库每本都有长期轮换；只有实际过渡池才有“凑齐4本”门槛时间。
    book_metrics = {}
    for stage_id in book_stages:
        cfg = supply_config[stage_id]
        tier = cfg["node_tier"]
        book_type_count = len(stage_book_ids[stage_id])
        rotation_years = float(cfg["book_rotation_years"])
        annual_books = book_type_count / rotation_years if rotation_years else 0.0
        resource_share = float(cfg["book_resource_share"])
        pool_count = len({r["pool_id"] for r in pool_groups.get(stage_id, [])})
        books_per_pool = (len(pool_groups[stage_id]) / pool_count) if pool_count else 0
        books_required = 4 if pool_count else 0
        expected_access_years = ""
        expected_mastery_years = ""
        study_days_per_book = float(cfg["book_study_days_per_book"])
        study_days_required = 0
        if pool_count and book_type_count:
            relevant_rate = annual_books * books_per_pool / book_type_count
            expected_access = 4.0 / relevant_rate * float(cfg["book_duplicate_overhead"])
            study_days_required = int(books_required * study_days_per_book)
            expected_mastery = expected_access + study_days_required / 365.0
            expected_access_years = round(expected_access, 2)
            expected_mastery_years = round(expected_mastery, 2)
        stage_budget = float(cfg["stage_year_budget"])
        headroom = round(stage_budget - float(expected_mastery_years), 2) if expected_mastery_years != "" else ""
        book_metrics[stage_id] = {
            "book_type_count": book_type_count,
            "pool_count": pool_count,
            "books_per_pool": int(books_per_pool),
            "expected_access_years": expected_access_years,
            "expected_mastery_years": expected_mastery_years,
            "stage_budget_years": stage_budget,
            "headroom_years": headroom,
        }
        book_rows.append({
            "stage_id": stage_id, "display_name": cfg["display_name"], "node_tier": tier,
            "book_type_count": book_type_count, "stage_pool_count": pool_count,
            "books_per_pool": int(books_per_pool), "books_required": books_required,
            "rotation_years": round(rotation_years, 1), "annual_new_books": round(annual_books, 4),
            "study_days_per_book": round(study_days_per_book, 1), "study_days_required": study_days_required,
            "resource_share": resource_share, "challenge_share": round(1.0 - resource_share, 4),
            "expected_access_years": expected_access_years,
            "expected_mastery_years": expected_mastery_years,
            "stage_year_budget": round(stage_budget, 1), "headroom_years": headroom,
        })
        for source, opportunities, share in (
            ("resource_point", resource_opportunities[tier], resource_share),
            ("challenge_point", challenge_opportunities[tier], 1.0 - resource_share),
        ):
            source_supply = annual_books * share
            probability = source_supply / opportunities
            fit_rows.append({
                "stage_id": stage_id, "display_name": cfg["display_name"], "node_tier": tier,
                "item_class": "book", "source_type": source,
                "yearly_opportunities": round(opportunities, 4),
                "target_yearly_supply": round(source_supply, 4),
                "drop_probability": round(probability, 6), "drop_percent": round(probability * 100.0, 2),
                "status": "PASS" if probability <= 0.35 else "FAIL",
            })

    # 各道途的池级卡点：这是长期聚合拟合，不是假装已经完成游戏内随机模拟。
    path_name_by_id = {}
    for row in books:
        if row["origin"] == "path":
            path_name_by_id[row["path_id"]] = row["path_name"]
    path_pool_rows = defaultdict(list)
    for pool_id, entries in pool_entries_by_id.items():
        target_realm_id = entries[0]["target_realm_id"]
        stage_id = realm_to_stage[target_realm_id]
        metrics = book_metrics[stage_id]
        expected_mastery = metrics["expected_mastery_years"]
        budget = metrics["stage_budget_years"]
        blocked = expected_mastery != "" and float(expected_mastery) > budget
        row = {
            "path_id": entries[0]["path_id"],
            "path_name": path_name_by_id.get(entries[0]["path_id"], entries[0]["path_id"]),
            "pool_id": pool_id,
            "target_realm_id": target_realm_id,
            "stage_id": stage_id,
            "pool_book_count": len(entries),
            "path_book_count": sum(1 for r in entries if r["origin"] == "path"),
            "shared_book_count": sum(1 for r in entries if r["origin"] == "shared"),
            "expected_mastery_years": expected_mastery,
            "stage_year_budget": budget,
            "headroom_years": round(budget - float(expected_mastery), 2) if expected_mastery != "" else "",
            "structural_lock_rate": 1.0 if blocked else 0.0,
            "status": "FAIL" if blocked else "PASS",
        }
        path_pool_rows[row["path_id"]].append(row)
        path_lock_rows.append(row)
    for path_id, rows in path_pool_rows.items():
        path_rate = sum(r["structural_lock_rate"] for r in rows) / len(rows)
        for row in rows:
            row["path_transition_count"] = len(rows)
            row["path_structural_lock_rate"] = round(path_rate, 4)

    check("path_pool_structure", all(
        r["pool_book_count"] == 10 and r["path_book_count"] == 6 and r["shared_book_count"] == 4
        for r in path_lock_rows
    ), f"{len(path_lock_rows)} pools", "每池6本道途+4本共享", "道途阶段池结构")
    blocked_transitions = sum(1 for r in path_lock_rows if r["status"] == "FAIL")
    check("path_lock_rate", blocked_transitions == 0,
          f"{blocked_transitions}/{len(path_lock_rows)}", "0/{0}".format(len(path_lock_rows)),
          "结构性卡点率（预计掌握时间超出阶段预算）")

    for row in material_rows:
        expected = 1.50 if row["material_class"] == "minor" else 1.25
        check(f"coverage_{row['stage_id']}_{row['material_class']}", abs(row["coverage_ratio"] - expected) < 0.001,
              row["coverage_ratio"], expected, f"{row['display_name']} {row['material_class']}供给缓冲")
        check(f"share_{row['stage_id']}_{row['material_class']}", abs(row["resource_share"] + row["challenge_share"] - 1.0) < 0.0001,
              row["resource_share"] + row["challenge_share"], 1.0, "两条稳定来源占比")
    for row in book_rows:
        check(f"share_{row['stage_id']}_book", abs(row["resource_share"] + row["challenge_share"] - 1.0) < 0.0001,
              row["resource_share"] + row["challenge_share"], 1.0, "功法书两条稳定来源占比")
        if row["expected_mastery_years"] != "":
            check(f"book_access_{row['stage_id']}", row["expected_mastery_years"] <= row["stage_year_budget"],
                  row["expected_mastery_years"], f"<= {row['stage_year_budget']}", "阶段池凑齐并掌握4本预计时间")
    growth_gate_rows = [r for r in book_rows if r["stage_id"] in promotion_stages]
    growth_gate_ok = all(
        r["expected_mastery_years"] != "" and r["expected_mastery_years"] <= r["stage_year_budget"]
        for r in growth_gate_rows
    )
    check("growth_book_gate", growth_gate_ok,
          "/".join(f"{r['stage_id']}:{r['expected_mastery_years']}/{r['stage_year_budget']}" for r in growth_gate_rows),
          "各阶段预计掌握时间 <= 20/40/60年", "120年成长锚点的功法门槛余量")
    max_probability = max(r["drop_probability"] for r in fit_rows)
    check("max_drop_probability", max_probability <= 0.35, round(max_probability, 6), "<= 0.35", "所有类别使用独立投放判定")

    _write(output / "cultivation_material_supply.csv", material_rows, list(material_rows[0].keys()))
    _write(output / "cultivation_book_supply.csv", book_rows, list(book_rows[0].keys()))
    _write(output / "cultivation_source_fit.csv", fit_rows, list(fit_rows[0].keys()))
    _write(output / "cultivation_path_lock_fit.csv", path_lock_rows, list(path_lock_rows[0].keys()))
    _write(output / "cultivation_supply_checks.csv", checks, list(checks[0].keys()))

    return {
        "materials": material_rows,
        "books": book_rows,
        "source_fit": fit_rows,
        "path_lock_fit": path_lock_rows,
        "checks": checks,
        "resource_opportunities": resource_opportunities,
        "challenge_opportunities": challenge_opportunities,
        "world_distribution": {
            "map_cells": map_cells,
            "resource_point_counts": resource_counts,
            "challenge_point_counts": challenge_counts,
            "resource_point_total": sum(resource_counts.values()),
            "challenge_point_total": challenge_total,
            "cells_per_challenge_point": round(cells_per_challenge, 2),
        },
        "all_pass": all(r["status"] == "PASS" for r in checks),
        "max_drop_probability": max_probability,
    }
