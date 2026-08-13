#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""E锚·尺② D 拓扑手术（v3）：酒馆 64→32、锚点 68→41（≈60%）、产出点提度≥2。
关键设计：
- 酒馆保留格 = 候选删除锚点所在格（删 primary 锚点时同格酒馆作迁移候选）→ 其余补 x+y 偶格。
- 提度 = 产出点"挂预保留锚点边数 ≥2"（删锚点删掉原边后仍度≥2）。
- 删锚点：primary 迁移 + 挂锚叶子重挂 + BFS 连通 + primary=1 校验。
改 m1_default.json（共享契约），需同步 m1_scenario_validator.gd 硬编码数量与 manifest sha256。
"""
import json
import sys
from collections import defaultdict

SCENARIO = "data/scenarios/m1_default.json"
TAVERN_TARGET = 32
ANCHOR_TARGET = 41
PRODUCE_TYPES = {"resource_site", "challenge_site"}


def load():
    with open(SCENARIO, "r", encoding="utf-8-sig") as f:
        return json.load(f)


def save(m):
    with open(SCENARIO, "w", encoding="utf-8") as f:
        json.dump(m, f, ensure_ascii=False, indent=2)


def build_graph(locations, routes):
    loc_set = {l["location_id"] for l in locations}
    adj = defaultdict(set)
    for r in routes:
        a, b = r["from_location_id"], r["to_location_id"]
        if a in loc_set and b in loc_set:
            adj[a].add(b)
            adj[b].add(a)
    return loc_set, adj


def make_route(a, b, d):
    # 场景 route 契约：route_id（稳定定义ID）+ distance_units（正整数，运行时 route.distance 直接读此值）+ bidirectional
    return {
        "route_id": "route_%s_to_%s" % (a, b),
        "from_location_id": a,
        "to_location_id": b,
        "distance_units": max(1, int(round(d))),
        "bidirectional": True,
    }


def connected(loc_set, adj):
    if not loc_set:
        return True
    start = next(iter(loc_set))
    seen = {start}
    stack = [start]
    while stack:
        cur = stack.pop()
        for nb in adj.get(cur, set()):
            if nb in loc_set and nb not in seen:
                seen.add(nb)
                stack.append(nb)
    return len(seen) == len(loc_set)


def primary_ok(locations):
    prim_cnt = defaultdict(int)
    for l in locations:
        if l.get("is_primary"):
            prim_cnt[l.get("cell_id", "")] += 1
    return all(n == 1 for n in prim_cnt.values())


def cell_xy(cell_id):
    try:
        parts = cell_id.split("_")
        return (int(parts[1][1:]), int(parts[2][1:]))
    except Exception:
        return (-1, -1)


def pos(l):
    return (int(l.get("subgrid_x", 0)), int(l.get("subgrid_y", 0)))


def manhattan(a, b):
    return abs(a[0] - b[0]) + abs(a[1] - b[1])


def nearest_kept_anchor(leaf_id, anchors, keep_anchor_ids, exclude, adj):
    best, best_d = None, None
    for a in anchors:
        aid = a["location_id"]
        if aid in keep_anchor_ids and aid != exclude and aid not in adj.get(leaf_id, set()):
            d = manhattan(pos(adj_leaf_pos[leaf_id] if False else leaf_by_id[leaf_id]), pos(a)) if False else 0
            d = manhattan(leaf_by_id[leaf_id], pos(a))
            if best_d is None or d < best_d:
                best_d = d
                best = aid
    return best, best_d


leaf_by_id = {}
adj_leaf_pos = {}


def main():
    global leaf_by_id
    m = load()
    locations = m["locations"]
    routes = m["routes"]
    leaf_by_id = {l["location_id"]: pos(l) for l in locations}
    print("初始: locations=%d routes=%d" % (len(locations), len(routes)))

    # ---- 1) 锚点删除候选（非primary优先→度数升序→id序，前 27）----
    _, adj0 = build_graph(locations, routes)
    anchors = [l for l in locations if str(l.get("location_type")) == "travel_anchor"]
    cand = sorted(
        anchors,
        key=lambda l: (1 if l.get("is_primary") else 0, len(adj0.get(l["location_id"], set())), l["location_id"]),
    )
    delete_candidates = [a["location_id"] for a in cand[: (len(anchors) - ANCHOR_TARGET)]]
    keep_anchor_ids = {a["location_id"] for a in cand[(len(anchors) - ANCHOR_TARGET):]}
    cand_cells = []
    for aid in delete_candidates:
        c = leaf_by_id and None
        for l in locations:
            if l["location_id"] == aid:
                cand_cells.append(l.get("cell_id", ""))
                break

    # ---- 2) 酒馆保留格 = 候选锚点格优先 + 补 x+y 偶格至 32 ----
    taverns = [l for l in locations if str(l.get("location_type")) == "tavern"]
    keep_tavern = set()
    for t in taverns:
        if t["cell_id"] in cand_cells:
            keep_tavern.add(t["location_id"])
    for t in sorted(taverns, key=lambda l: (sum(cell_xy(l["cell_id"])), l["location_id"])):
        if len(keep_tavern) >= TAVERN_TARGET:
            break
        if sum(cell_xy(t["cell_id"])) % 2 == 0:
            keep_tavern.add(t["location_id"])
    drop_tavern = {t["location_id"] for t in taverns if t["location_id"] not in keep_tavern}
    routes = [r for r in routes if r["from_location_id"] not in drop_tavern and r["to_location_id"] not in drop_tavern]
    locations = [l for l in locations if l["location_id"] not in drop_tavern]
    print("酒馆: 保留 %d 删 %d" % (len(keep_tavern), len(drop_tavern)))

    # ---- 3) 提度：产出点"挂预保留锚点边数 ≥2" ----
    loc_set, adj = build_graph(locations, routes)
    anchors = [l for l in locations if str(l.get("location_type")) == "travel_anchor"]
    added = 0
    for l in list(locations):
        if str(l.get("location_type")) not in PRODUCE_TYPES:
            continue
        kept_links = len([nb for nb in adj.get(l["location_id"], set()) if nb in keep_anchor_ids])
        need = 2 - kept_links
        for _ in range(max(0, need)):
            best, best_d = None, None
            for a in anchors:
                aid = a["location_id"]
                if aid in keep_anchor_ids and aid not in adj.get(l["location_id"], set()):
                    d = manhattan(pos(l), pos(a))
                    if best_d is None or d < best_d:
                        best_d = d
                        best = aid
            if best is None:
                break
            routes.append(make_route(l["location_id"], best, best_d))
            adj[l["location_id"]].add(best)
            adj[best].add(l["location_id"])
            added += 1
    print("提度新增边: %d" % added)

    # ---- 4) 正式删锚点 ----
    by_id = {l["location_id"]: l for l in locations}
    deleted = 0
    target_del = len(delete_candidates)
    for anchor_id in delete_candidates:
        if deleted >= target_del:
            break
        anchor = by_id.get(anchor_id)
        if anchor is None:
            continue
        cell = anchor.get("cell_id", "")
        cell_locs = [l for l in locations if l.get("cell_id") == cell]
        migration = None
        if anchor.get("is_primary"):
            migs = [l for l in cell_locs if l["location_id"] != anchor_id]
            migs.sort(key=lambda l: (0 if str(l.get("location_type")) == "tavern" else 1, l["location_id"]))
            migration = migs[0] if migs else None
            if migration is None:
                continue
        # 挂在该锚点、且无保留锚点冗余的叶子（酒馆/产出点）→ 重挂到最近保留锚点
        leaves = []
        for l in locations:
            if l["location_id"] == anchor_id:
                continue
            if anchor_id not in adj.get(l["location_id"], set()):
                continue
            if str(l.get("location_type")) not in ("tavern", "resource_site", "challenge_site"):
                continue
            kept = len([nb for nb in adj.get(l["location_id"], set()) if nb in keep_anchor_ids and nb != anchor_id])
            if kept < 1:
                leaves.append(l)
        test_locs = [l for l in locations if l["location_id"] != anchor_id]
        test_routes = [r for r in routes if r["from_location_id"] != anchor_id and r["to_location_id"] != anchor_id]
        test_extra = []
        ok = True
        for leaf in leaves:
            best, best_d = None, None
            for a in anchors:
                aid = a["location_id"]
                if aid in keep_anchor_ids and aid != anchor_id and aid not in adj.get(leaf["location_id"], set()):
                    d = manhattan(pos(leaf), pos(a))
                    if best_d is None or d < best_d:
                        best_d = d
                        best = aid
            if best is None:
                ok = False
                break
            test_routes.append(make_route(leaf["location_id"], best, best_d))
            test_extra.append((leaf["location_id"], best))
        if not ok:
            continue
        if migration is not None:
            test_locs = [{**l, "is_primary": True} if l["location_id"] == migration["location_id"] else l for l in test_locs]
        tset, tadj = build_graph(test_locs, test_routes)
        if not connected(tset, tadj) or not primary_ok(test_locs):
            continue
        locations = test_locs
        routes = test_routes
        for la, lb in test_extra:
            adj[la].add(lb)
            adj[lb].add(la)
        adj.pop(anchor_id, None)
        by_id = {l["location_id"]: l for l in locations}
        deleted += 1
    print("锚点正式删除: %d / %d" % (deleted, target_del))

    # ---- 5) 角色迁移：location 指向已删地点（酒馆）的角色 → 同格保留地点 ----
    loc_ids = {l["location_id"] for l in locations}
    by_cell_loc = defaultdict(list)
    for l in locations:
        by_cell_loc[l.get("cell_id", "")].append(l)
    moved = 0
    for c in m.get("characters", []):
        if c.get("location_id") in loc_ids:
            continue
        cands = by_cell_loc.get(c.get("cell_id", ""), [])
        cands.sort(key=lambda l: (0 if str(l.get("location_type")) == "travel_anchor" else 1, l["location_id"]))
        if cands:
            c["location_id"] = cands[0]["location_id"]
            moved += 1
    print("角色迁移: %d" % moved)

    # ---- 6) 最终校验 ----
    loc_set, adj = build_graph(locations, routes)
    conn = connected(loc_set, adj)
    pk = primary_ok(locations)
    n_anchor = sum(1 for l in locations if str(l.get("location_type")) == "travel_anchor")
    n_tavern = sum(1 for l in locations if str(l.get("location_type")) == "tavern")
    n_prod = [l for l in locations if str(l.get("location_type")) in PRODUCE_TYPES]
    prod_deg1 = [l["location_id"] for l in n_prod if len(adj.get(l["location_id"], set())) < 2]
    print("最终: locations=%d routes=%d 连通=%s primary_ok=%s" % (len(locations), len(routes), conn, pk))
    print("锚点=%d(目标41) 酒馆=%d(目标32) 产出点=%d(度<2: %d)" % (n_anchor, n_tavern, len(n_prod), len(prod_deg1)))
    if conn and pk and n_anchor <= ANCHOR_TARGET and n_tavern == TAVERN_TARGET and not prod_deg1:
        m["locations"] = locations
        m["routes"] = routes
        save(m)
        print("SAVED OK")
    else:
        print("校验未通过，未写入（可从 /tmp/m1_default.json.bak 恢复）")
        sys.exit(1)


if __name__ == "__main__":
    main()
