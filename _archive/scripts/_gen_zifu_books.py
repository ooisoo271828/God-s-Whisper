#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""缺陷#6-④：补齐 2 个道途×紫府空档组合（流云符/寒渊水各 +6 本 path 专属书），对齐 6+4=10 本/池标准。
生成：technique_definitions + technique_chapters + item_definitions + stage_book_pool_entries。
幂等：按 technique_id 前缀存在性跳过。写入后需同步 data_manifest.json sha256。"""
import csv
import hashlib
import os

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TABLES = os.path.join(BASE, "data", "tables")

# (path, 专属名字列表) —— 紫府档（修习于筑基 realm_foundation，突破到 realm_zifu）
PATCHES = [
    ("path_liuyun_talisman", [
        "流云遁天符", "九霄云箓", "云篆天书", "风雷灵符", "太乙云符", "浮光掠影符",
    ]),
    ("path_hanyuan_water", [
        "寒渊凝冰诀", "玄冰镇海典", "幽冥寒水功", "太阴凝霜术", "冰魄玄功", "寒渊龙息诀",
    ]),
]


def read_csv(name):
    p = os.path.join(TABLES, name)
    with open(p, encoding="utf-8-sig", newline="") as f:
        rows = list(csv.DictReader(f))
    with open(p, encoding="utf-8-sig", newline="") as f:
        fieldnames = list(csv.DictReader(f).fieldnames)
    return rows, fieldnames


def write_csv(name, rows, fieldnames):
    p = os.path.join(TABLES, name)
    with open(p, "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fieldnames)
        w.writeheader()
        w.writerows(rows)


def main():
    tdefs, tdefs_fn = read_csv("technique_definitions.csv")
    tchaps, tchaps_fn = read_csv("technique_chapters.csv")
    items, items_fn = read_csv("item_definitions.csv")
    pools, pools_fn = read_csv("stage_book_pool_entries.csv")

    existing_tids = {r["technique_id"] for r in tdefs}
    existing_items = {r["item_id"] for r in items}

    max_so = max(int(r["sort_order"]) for r in tdefs)
    so = max_so + 10
    ALL_PATHS = "path_taixu_sword|path_qingmu_vitality|path_xuanyue_body|path_chixiao_fire|path_liuyun_talisman|path_hanyuan_water"

    added_t = 0
    added_c = 0
    added_i = 0
    added_p = 0
    for path_id, names in PATCHES:
        pool_id = "pool_b2_%s_r4" % path_id
        existing_pool_rows = [r for r in pools if r["pool_id"] == pool_id]
        used_indexes = {int(r["pool_index"]) for r in existing_pool_rows}
        used_sort = {int(r["sort_order"]) for r in existing_pool_rows}
        next_index = max(used_indexes) + 1 if used_indexes else 1
        next_sort = max(used_sort) + 10 if used_sort else 10
        for name in names:
            hexid = hashlib.sha256(("b2_fill_%s_%s" % (path_id, name)).encode("utf-8")).hexdigest()[:16]
            tid = "technique_b2_%s" % hexid
            cid = "chapter_b2_%s_1" % hexid
            iid = "item_book_b2_%s" % hexid
            if tid in existing_tids or iid in existing_items:
                continue  # 幂等
            tdefs.append({
                "technique_id": tid, "display_name": name + "·紫府",
                "realm_id": "realm_foundation", "compatible_path_ids": path_id,
                "chapter_count": "1", "sort_order": str(so),
            })
            tchaps.append({
                "chapter_id": cid, "technique_id": tid,
                "volume_index": "1", "chapter_index": "1",
                "display_name": name + "·紫府", "sort_order": str(so),
            })
            items.append({
                "item_id": iid, "display_name": name + "·紫府",
                "item_category": "technique_manual", "is_stackable": "false",
                "max_stack": "1", "container_capacity": "0",
                "content_chapter_ids": cid, "description": name + "·紫府",
            })
            pools.append({
                "pool_id": pool_id, "path_id": path_id, "target_realm_id": "realm_zifu",
                "pool_index": str(next_index), "book_item_id": iid,
                "technique_id": tid, "origin": "path", "sort_order": str(next_sort),
            })
            added_t += 1
            added_c += 1
            added_i += 1
            added_p += 1
            existing_tids.add(tid)
            existing_items.add(iid)
            next_index += 1
            next_sort += 10
            so += 10

    write_csv("technique_definitions.csv", tdefs, tdefs_fn)
    write_csv("technique_chapters.csv", tchaps, tchaps_fn)
    write_csv("item_definitions.csv", items, items_fn)
    write_csv("stage_book_pool_entries.csv", pools, pools_fn)
    print("added: techniques=%d chapters=%d items=%d pool_entries=%d" % (added_t, added_c, added_i, added_p))


if __name__ == "__main__":
    main()
