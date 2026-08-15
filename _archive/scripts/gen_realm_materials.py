# -*- coding: utf-8 -*-
"""W3 材料境界化（R3）：item_definitions.csv 追加每境界突破丹/界核。

- 小境破关丹（substage_breakthrough 用，按当前境界）：
    item_breakthrough_pill_taixi / _lianqi / _zhuj / _zifu
- 大境晋升核心（realm_breakthrough 用，按目标境界=下一阶）：
    item_realm_core_lianqi（→练气）/ _zhuj（→筑基）/ _zifu（→紫府）

旧的通用 item_breakthrough_pill / item_realm_core 保留不动（仍合法 item，供测试与兼容），
但节点掉落与初始发放改走境界专属物（见 node_drop_service / bootstrap）。

幂等：已存在则跳过追加；重算 item_definitions.csv 的 sha256 写回 manifest。
"""
import csv
import hashlib
import io
import json
import os

ROOT = "E:/VibeCoding/God's Whisper"
TABLES = os.path.join(ROOT, "data", "tables")
MANIFEST = os.path.join(ROOT, "data", "data_manifest.json")
ITEM_CSV = os.path.join(TABLES, "item_definitions.csv")

NEW_MATERIALS = [
    # item_id, display_name, category, description
    ("item_breakthrough_pill_taixi", "胎息破关丹", "breakthrough_material", "胎息期小阶段突破所需丹药"),
    ("item_breakthrough_pill_lianqi", "练气破关丹", "breakthrough_material", "练气期小阶段突破所需丹药"),
    ("item_breakthrough_pill_zhuj", "筑基破关丹", "breakthrough_material", "筑基期小阶段突破所需丹药"),
    ("item_breakthrough_pill_zifu", "紫府破关丹", "breakthrough_material", "紫府期小阶段突破所需丹药"),
    ("item_realm_core_lianqi", "练气晋升核心", "realm_breakthrough_material", "突破至练气境所需核心"),
    ("item_realm_core_zhuj", "筑基晋升核心", "realm_breakthrough_material", "突破至筑基境所需核心"),
    ("item_realm_core_zifu", "紫府晋升核心", "realm_breakthrough_material", "突破至紫府境所需核心"),
]


def sha256_file(path):
    h = hashlib.sha256()
    with io.open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def read_rows(path):
    with io.open(path, "r", encoding="utf-8-sig", newline="") as f:
        reader = csv.DictReader(f)
        rows = list(reader)
        fields = reader.fieldnames
    return rows, fields


def main():
    rows, fields = read_rows(ITEM_CSV)
    existing = {r["item_id"] for r in rows}
    added = 0
    for item_id, display_name, category, desc in NEW_MATERIALS:
        if item_id in existing:
            continue
        rows.append({
            "item_id": item_id,
            "display_name": display_name,
            "item_category": category,
            "is_stackable": "true",
            "max_stack": "99",
            "container_capacity": "0",
            "content_chapter_ids": "",
            "description": desc,
        })
        added += 1

    with io.open(ITEM_CSV, "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        for row in rows:
            w.writerow(row)

    with io.open(MANIFEST, "r", encoding="utf-8") as f:
        manifest = json.load(f)
    for entry in manifest["files"]:
        if entry["path"] == "res://data/tables/item_definitions.csv":
            entry["sha256"] = sha256_file(ITEM_CSV)
    with io.open(MANIFEST, "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
        f.write("\n")

    print("W3 材料境界化完成：新增 %d 行（已存在跳过），item_definitions sha256=%s" % (added, sha256_file(ITEM_CSV)))


if __name__ == "__main__":
    main()
