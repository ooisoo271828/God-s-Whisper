"""尺① Tier1 + Tier3(write_technique 候选行) 数据层改动。
- node_drop_pools.csv：12 条 book_realm 掉率整体 ×2（集中在资源点/挑战点）。
- planning_strategies.csv：追加 strategy_write_technique 候选行（幂等）。
- 重算两表 sha256（原始字节，含 BOM）并打印，供同步 data_manifest.json。
约定：CSV 带 BOM，读写用 utf-8-sig。
"""
import csv
import hashlib
import io
import os

ROOT = "E:/VibeCoding/God's Whisper/data/tables"

NODE_POOL = os.path.join(ROOT, "node_drop_pools.csv")
STRAT = os.path.join(ROOT, "planning_strategies.csv")

# 资源点 / 挑战点 各自的新掉率
RES_MAP = {"qi_refining": "0.18", "foundation": "0.20", "zifu": "0.26"}
CHA_MAP = {"qi_refining": "0.22", "foundation": "0.24", "zifu": "0.30"}


def bump_node_pools():
    rows = []
    changed = 0
    with io.open(NODE_POOL, "r", encoding="utf-8-sig", newline="") as f:
        reader = csv.DictReader(f)
        fieldnames = reader.fieldnames
        for row in reader:
            if row.get("payload_kind") == "book_realm":
                realm = row.get("payload_ref", "").replace("realm_", "", 1)
                pool = row.get("pool_id", "")
                if pool.startswith("resource"):
                    new = RES_MAP.get(realm)
                elif pool.startswith("challenge"):
                    new = CHA_MAP.get(realm)
                else:
                    new = None
                if new is not None and row.get("drop_chance") != new:
                    row["drop_chance"] = new
                    changed += 1
            rows.append(row)
    with io.open(NODE_POOL, "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fieldnames)
        w.writeheader()
        for row in rows:
            w.writerow(row)
    return changed


def append_write_strategy():
    # 读现有 strategy_id 集合
    existing = set()
    with io.open(STRAT, "r", encoding="utf-8-sig", newline="") as f:
        for row in csv.DictReader(f):
            existing.add(row.get("strategy_id", ""))
    if "strategy_write_technique" in existing:
        return 0
    new_row = [
        "strategy_write_technique",  # strategy_id
        "抄录功法传布",                # display_name
        "cultivation",                # domain
        "cultivation",                # goal_category
        "",                           # issue_type_id
        "bottleneck_technique_learning",  # bottleneck_id
        "write_technique",           # plan_step_kind
        "-1", "2", "-1", "1", "0",    # risk/ambition/time/promise/suspicion weight
        "false", "29",               # requires_organization, sort_order
    ]
    with io.open(STRAT, "a", encoding="utf-8-sig", newline="") as f:
        f.write(",".join(new_row) + "\n")
    return 1


def sha256_file(path):
    h = hashlib.sha256()
    with io.open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


if __name__ == "__main__":
    c1 = bump_node_pools()
    c2 = append_write_strategy()
    print("node_drop_pools changed rows:", c1)
    print("planning_strategies appended rows:", c2)
    print("node_drop_pools sha256:", sha256_file(NODE_POOL))
    print("planning_strategies sha256:", sha256_file(STRAT))
