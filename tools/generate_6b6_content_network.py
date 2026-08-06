#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""批次 6 / 6B.6：资源点与挑战点内容网络确定性布点生成器。

设计约束（对应《批次6_40x40亚格空间重构工作方案与施工计划》6B.6）：
  - 分档数量直接读取 economy_model/config/resource_nodes.csv（A/B/C = 3/6/12），
    地图侧不另写一套魔数；挑战点沿用同一档位分布。
  - 资源点避开宗门领地与重要据点：候选宏格仅取 owner_organization_id 为空的荒野格。
  - 荒野更密集且更可能出现高阶点：A 档资源只投在荒野 rich 格，B 档放宽到 rich|normal，
    C 档放宽到全部荒野格；挑战点反向偏好（A 档只投荒野 poor 格，越凶险越高阶）。
  - 两类点是并行内容网络，可同宏格不同亚格，但不得因此视为同一地点：
    资源点固定落在宏格内亚格偏移 (2,2)，挑战点固定落在 (4,4)，
    与旅行锚点 (0,0)、既有特殊地点 (1,0) 三者互不重叠。
  - 空间铺开用"贪心最远点采样"（max-min 平方欧氏距离，并列取宏格序号小者），
    纯规则、无随机流，同输入必得同输出。
  - 既有 3 个内容点（玄砂矿窟 / 寒渊潭 / 焚风台）计入 21+21 总数并作为预置锚点，
    不改动其坐标与人物落点，只补打档位标签。

幂等：重复执行会先清除上一轮生成的 location_resource_* / location_challenge_*
      及其路线，再重新生成，结果稳定。

用法： python tools/generate_6b6_content_network.py [--check]
      --check 只校验现有场景是否与生成结果一致（不写文件），用于 CI/回归。
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCENARIO_PATH = os.path.join(ROOT, "data", "scenarios", "m1_default.json")
MANIFEST_PATH = os.path.join(ROOT, "data", "data_manifest.json")
NODE_TIER_PATH = os.path.join(ROOT, "economy_model", "config", "resource_nodes.csv")

RESOURCE_SUBGRID_OFFSET = (2, 2)
CHALLENGE_SUBGRID_OFFSET = (4, 4)
CONTENT_ROUTE_DISTANCE = 100

# 既有内容点：definition_id -> (网络, 档位)
PREPLACED = {
    "location_xuansha_mine": ("resource", "a"),
    "location_hanyuan_pool": ("resource", "a"),
    "location_burning_wind_platform": ("challenge", "a"),
}

TERRAIN_WORDS = [
    "青崖", "黑石", "白泉", "赤壁", "苍林", "寒溪", "风隘", "雾泽",
    "碧潭", "荒丘", "云梯", "断岗", "流沙", "古松", "星陨", "龙脊",
]
RESOURCE_KIND = {"a": "灵髓脉", "b": "灵材场", "c": "采灵点"}
CHALLENGE_KIND = {"a": "凶穴", "b": "险径", "c": "试炼地"}


def read_tier_counts() -> list[tuple[str, int]]:
    with io.open(NODE_TIER_PATH, encoding="utf-8-sig", newline="") as handle:
        rows = list(csv.DictReader(handle))
    counts = [(row["node_tier"].strip().lower(), int(row["node_count"])) for row in rows]
    if [t for t, _ in counts] != ["a", "b", "c"]:
        raise SystemExit("resource_nodes.csv 档位必须是 A/B/C 三档，实际=%s" % counts)
    return counts


def load_json(path: str) -> dict:
    with io.open(path, encoding="utf-8") as handle:
        return json.load(handle)


def dump_json_crlf(path: str, document: dict) -> None:
    text = json.dumps(document, ensure_ascii=False, indent=2)
    text = text.replace("\r\n", "\n").replace("\n", "\r\n") + "\r\n"
    with io.open(path, "w", encoding="utf-8", newline="") as handle:
        handle.write(text)


def cell_key(cell: dict) -> str:
    return "%d,%d" % (int(cell["x"]), int(cell["y"]))


def greedy_spread(pool: list[dict], count: int, placed: list[tuple[int, int]]) -> list[dict]:
    """贪心最远点采样：每次取"到已放置点最小距离"最大的宏格，并列取序号小者。"""
    chosen: list[dict] = []
    remaining = list(pool)
    for _ in range(count):
        if not remaining:
            raise SystemExit("候选宏格不足，无法完成布点。")
        best_index = -1
        best_score = -1
        for index, cell in enumerate(remaining):
            cx, cy = int(cell["x"]), int(cell["y"])
            if placed:
                score = min((cx - px) ** 2 + (cy - py) ** 2 for px, py in placed)
            else:
                score = 1 << 30
            if score > best_score:
                best_score = score
                best_index = index
        picked = remaining.pop(best_index)
        chosen.append(picked)
        placed.append((int(picked["x"]), int(picked["y"])))
    return chosen


def make_display_name(network: str, tier: str, x: int, y: int, used: set[str]) -> str:
    kind = RESOURCE_KIND[tier] if network == "resource" else CHALLENGE_KIND[tier]
    start = (x * 7 + y * 13) % len(TERRAIN_WORDS)
    for step in range(len(TERRAIN_WORDS)):
        name = TERRAIN_WORDS[(start + step) % len(TERRAIN_WORDS)] + kind
        if name not in used:
            used.add(name)
            return name
    name = "%s%s%d%d" % (TERRAIN_WORDS[start], kind, x, y)
    used.add(name)
    return name


def build(document: dict) -> dict:
    cells = document["cells"]
    cell_by_key = {cell_key(cell): cell for cell in cells}
    tier_counts = read_tier_counts()

    # 1. 清除上一轮生成物，保持幂等。
    generated_prefixes = ("location_resource_", "location_challenge_")
    kept_locations = [
        loc for loc in document["locations"]
        if not str(loc["location_id"]).startswith(generated_prefixes)
    ]
    generated_ids = {
        str(loc["location_id"]) for loc in document["locations"]
        if str(loc["location_id"]).startswith(generated_prefixes)
    }
    kept_routes = [
        route for route in document["routes"]
        if str(route["from_location_id"]) not in generated_ids
        and str(route["to_location_id"]) not in generated_ids
    ]

    # 2. 既有内容点：补档位标签，并作为预置锚点。
    placed_by_network: dict[str, list[tuple[int, int]]] = {"resource": [], "challenge": []}
    used_cells: dict[str, set[str]] = {"resource": set(), "challenge": set()}
    preplaced_tier_used: dict[str, dict[str, int]] = {
        "resource": {"a": 0, "b": 0, "c": 0},
        "challenge": {"a": 0, "b": 0, "c": 0},
    }
    for loc in kept_locations:
        location_id = str(loc["location_id"])
        if location_id not in PREPLACED:
            continue
        network, tier = PREPLACED[location_id]
        cell = cell_by_key_lookup(cells, str(loc["cell_id"]))
        tag = "%s_tier_%s" % (network, tier)
        tags = list(loc.get("content_tags", []))
        if tag not in tags:
            tags.append(tag)
        loc["content_tags"] = tags
        placed_by_network[network].append((int(cell["x"]), int(cell["y"])))
        used_cells[network].add(cell_key(cell))
        preplaced_tier_used[network][tier] += 1

    wilderness = [cell for cell in cells if not cell.get("owner_organization_id")]
    by_abundance = {
        "rich": [c for c in wilderness if c["abundance_tier"] == "rich"],
        "normal": [c for c in wilderness if c["abundance_tier"] == "normal"],
        "poor": [c for c in wilderness if c["abundance_tier"] == "poor"],
    }
    tier_pool_rules = {
        "resource": {"a": ["rich"], "b": ["rich", "normal"], "c": ["rich", "normal", "poor"]},
        "challenge": {"a": ["poor"], "b": ["poor", "normal"], "c": ["poor", "normal", "rich"]},
    }

    new_locations: list[dict] = []
    new_routes: list[dict] = []
    used_names: set[str] = {str(loc["display_name"]) for loc in kept_locations}

    for network in ("resource", "challenge"):
        offset = RESOURCE_SUBGRID_OFFSET if network == "resource" else CHALLENGE_SUBGRID_OFFSET
        location_type = "resource_site" if network == "resource" else "challenge_site"
        for tier, total in tier_counts:
            need = total - preplaced_tier_used[network][tier]
            if need < 0:
                raise SystemExit("%s 档位 %s 的预置点已超过目标数量。" % (network, tier))
            pool = []
            for abundance in tier_pool_rules[network][tier]:
                for cell in by_abundance[abundance]:
                    if cell_key(cell) not in used_cells[network]:
                        pool.append(cell)
            pool.sort(key=lambda c: (int(c["y"]), int(c["x"])))
            for cell in greedy_spread(pool, need, placed_by_network[network]):
                x, y = int(cell["x"]), int(cell["y"])
                used_cells[network].add(cell_key(cell))
                location_id = "location_%s_%s_x%d_y%d" % (network, tier, x, y)
                new_locations.append({
                    "location_id": location_id,
                    "cell_id": str(cell["cell_id"]),
                    "location_type": location_type,
                    "display_name": make_display_name(network, tier, x, y, used_names),
                    "is_primary": False,
                    "content_tags": ["%s_tier_%s" % (network, tier), "wilderness_content"],
                    "subgrid_x": x * 5 + offset[0],
                    "subgrid_y": y * 5 + offset[1],
                })
                new_routes.append({
                    "route_id": "route_%s_to_anchor" % location_id[len("location_"):],
                    "from_location_id": "location_cell_x%d_y%d_anchor" % (x, y),
                    "to_location_id": location_id,
                    "distance_units": CONTENT_ROUTE_DISTANCE,
                    "bidirectional": True,
                })

    new_locations.sort(key=lambda loc: str(loc["location_id"]))
    new_routes.sort(key=lambda route: str(route["route_id"]))
    document["locations"] = kept_locations + new_locations
    document["routes"] = kept_routes + new_routes
    return document


def cell_by_key_lookup(cells: list[dict], cell_id: str) -> dict:
    for cell in cells:
        if str(cell["cell_id"]) == cell_id:
            return cell
    raise SystemExit("未找到宏格：%s" % cell_id)


def update_manifest(scenario_path: str) -> str:
    with io.open(scenario_path, "rb") as handle:
        digest = hashlib.sha256(handle.read()).hexdigest()
    manifest = load_json(MANIFEST_PATH)
    for entry in manifest["files"]:
        if entry["path"].endswith("m1_default.json"):
            entry["sha256"] = digest
    text = json.dumps(manifest, ensure_ascii=False, indent=2)
    text = text.replace("\r\n", "\n").replace("\n", "\r\n") + "\r\n"
    with io.open(MANIFEST_PATH, "w", encoding="utf-8", newline="") as handle:
        handle.write(text)
    return digest


def summarize(document: dict) -> str:
    counts: dict[str, int] = {}
    for loc in document["locations"]:
        for tag in loc.get("content_tags", []):
            if tag.startswith(("resource_tier_", "challenge_tier_")):
                counts[tag] = counts.get(tag, 0) + 1
    parts = ["%s=%d" % (key, counts[key]) for key in sorted(counts)]
    return "LOCATIONS=%d ROUTES=%d %s" % (
        len(document["locations"]), len(document["routes"]), " ".join(parts)
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true", help="只校验，不写文件")
    args = parser.parse_args()

    original_text = io.open(SCENARIO_PATH, encoding="utf-8", newline="").read()
    document = json.loads(original_text)
    document = build(document)

    new_text = json.dumps(document, ensure_ascii=False, indent=2)
    new_text = new_text.replace("\r\n", "\n").replace("\n", "\r\n") + "\r\n"

    if args.check:
        if new_text != original_text:
            print("CHECK_FAIL 场景内容网络与生成器输出不一致，请重新运行生成器。")
            return 1
        print("CHECK_OK " + summarize(document))
        return 0

    dump_json_crlf(SCENARIO_PATH, document)
    digest = update_manifest(SCENARIO_PATH)
    print(summarize(document))
    print("SCENARIO_SHA256=" + digest)
    return 0


if __name__ == "__main__":
    sys.exit(main())
