# -*- coding: utf-8 -*-
"""W2 掉落分层（R0）：node_drop_pools.csv 书/材料掉落改为"按操作者境界相对"。

- 旧：book_realm,<固定境界>  →  每节点定死掉哪阶书。
- 新：book_realm_relative,primary（主掉落=操作者 next_realm 书，chance 0.30）
       book_realm_relative,secondary（次掉落=+1 阶书，chance 0.15）
- 旧：item,item_breakthrough_pill / item,item_realm_core  →  通用材料。
- 新：item_realm_relative,pill_current（操作者当前境界破关丹）
       item_realm_relative,core_next（操作者下一境界晋升核心）

"点不再定书境界"：掉落语义由 node_drop_service 按操作者 realm 实时计算（见其 _apply_drop）。
本脚本只把数据从"固定境界"改写为"相对关键字"，并同步 manifest sha。

幂等：重跑产出完全一致。
"""
import csv
import hashlib
import io
import json
import os

ROOT = "E:/VibeCoding/God's Whisper"
TABLES = os.path.join(ROOT, "data", "tables")
MANIFEST = os.path.join(ROOT, "data", "data_manifest.json")
POOL_CSV = os.path.join(TABLES, "node_drop_pools.csv")

PRIMARY_CHANCE = "0.30"
SECONDARY_CHANCE = "0.15"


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
    rows, fields = read_rows(POOL_CSV)
    out = []
    pools_with_book = []
    for r in rows:
        kind = r["payload_kind"]
        ref = r["payload_ref"]
        if kind == "book_realm":
            # 丢弃旧固定境界书行；记录该 pool 需要相对书掉落。
            pools_with_book.append(r["pool_id"])
            continue
        if kind == "book_realm_relative":
            # 重跑时清掉旧相对行，下面统一重建。
            continue
        if kind == "item" and ref == "item_breakthrough_pill":
            r = dict(r)
            r["payload_kind"] = "item_realm_relative"
            r["payload_ref"] = "pill_current"
            out.append(r)
            continue
        if kind == "item" and ref == "item_realm_core":
            r = dict(r)
            r["payload_kind"] = "item_realm_relative"
            r["payload_ref"] = "core_next"
            out.append(r)
            continue
        out.append(r)

    # 为每个曾有书掉落的 pool 重建主/次相对书掉落（顺序不影响 roll 语义）。
    seen = set()
    for pid in pools_with_book:
        if pid in seen:
            continue
        seen.add(pid)
        out.append({
            "pool_id": pid,
            "entry_id": pid + "_relative_primary",
            "rarity": "rare",
            "payload_kind": "book_realm_relative",
            "payload_ref": "primary",
            "qty_min": "1",
            "qty_max": "1",
            "weight": "0",
            "drop_chance": PRIMARY_CHANCE,
        })
        out.append({
            "pool_id": pid,
            "entry_id": pid + "_relative_secondary",
            "rarity": "rare",
            "payload_kind": "book_realm_relative",
            "payload_ref": "secondary",
            "qty_min": "1",
            "qty_max": "1",
            "weight": "0",
            "drop_chance": SECONDARY_CHANCE,
        })

    with io.open(POOL_CSV, "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        for row in out:
            w.writerow(row)

    with io.open(MANIFEST, "r", encoding="utf-8") as f:
        manifest = json.load(f)
    for entry in manifest["files"]:
        if entry["path"] == "res://data/tables/node_drop_pools.csv":
            entry["sha256"] = sha256_file(POOL_CSV)
    with io.open(MANIFEST, "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
        f.write("\n")

    print("W2 掉落分层完成：相对书掉落 pool 数=%d，node_drop_pools sha256=%s" % (len(seen), sha256_file(POOL_CSV)))


if __name__ == "__main__":
    main()
