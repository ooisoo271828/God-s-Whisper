# -*- coding: utf-8 -*-
"""W1 章节重构数据生成（A2 / C3）。

- technique_chapters.csv：每功法按档位（3/4/5 章）生成章节行。
- technique_definitions.csv：chapter_count 列同步。
- item_definitions.csv：content_chapter_ids 同步（人手可研习书的多章内容）。
- 重算三表 sha256 并写回 data_manifest.json。

幂等：重跑产出完全一致；档位分配按 realm 分组 + sort_order 稳定，确定性可复现。

档位分配（C3 / I6.3）：
  每个境界（realm_fetal_breath / qi_refining / foundation / zifu）的 b2 功法：
    ~10% 5 章（按 sort_order 末尾 10%）
    ~25% 4 章（次末尾 25%）
    其余  3 章
  6 本命名功法固定 3 章（基础入门，符合"绝大多数 3 章"）。
"""
import csv
import hashlib
import io
import json
import os

ROOT = "E:/VibeCoding/God's Whisper"
TABLES = os.path.join(ROOT, "data", "tables")
MANIFEST = os.path.join(ROOT, "data", "data_manifest.json")

TECH_CSV = os.path.join(TABLES, "technique_definitions.csv")
CHAPTER_CSV = os.path.join(TABLES, "technique_chapters.csv")
ITEM_CSV = os.path.join(TABLES, "item_definitions.csv")

NAMED_3CH = {
    "technique_taixu_foundation_sword",
    "technique_qingmu_breathing",
    "technique_xuanyue_body",
    "technique_chixiao_flame",
    "technique_liuyun_talisman",
    "technique_hanyuan_water",
}
NAMED_TECH_TO_ITEM = {
    "technique_taixu_foundation_sword": "item_foundation_manual_taixu",
    "technique_qingmu_breathing": "item_manual_qingmu",
    "technique_xuanyue_body": "item_manual_xuanyue",
    "technique_chixiao_flame": "item_manual_chixiao",
    "technique_liuyun_talisman": "item_manual_liuyun",
    "technique_hanyuan_water": "item_manual_hanyuan",
}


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


def assign_chapter_counts(tech_rows):
    """返回 technique_id -> chapter_count（确定性）。"""
    by_realm = {}
    for r in tech_rows:
        rid = r["technique_id"]
        realm = r["realm_id"]
        if rid in NAMED_3CH:
            continue
        by_realm.setdefault(realm, []).append(r)

    counts = {}
    for rid in NAMED_3CH:
        counts[rid] = 3

    for realm, rows in by_realm.items():
        rows_sorted = sorted(rows, key=lambda x: int(x["sort_order"]))
        n = len(rows_sorted)
        n5 = max(1, round(n * 0.10))
        n4 = max(1, round(n * 0.25))
        for i, r in enumerate(rows_sorted):
            if i >= n - n5:
                counts[r["technique_id"]] = 5
            elif i >= n - n5 - n4:
                counts[r["technique_id"]] = 4
            else:
                counts[r["technique_id"]] = 3
    return counts


def chapter_display(tech_display, n, total):
    if total == 1:
        return tech_display
    return "%s·第%d卷" % (tech_display, n)


def main():
    tech_rows, tech_fields = read_rows(TECH_CSV)
    counts = assign_chapter_counts(tech_rows)

    tech_out = []
    for r in tech_rows:
        r = dict(r)
        r["chapter_count"] = str(counts.get(r["technique_id"], 1))
        tech_out.append(r)

    chapter_rows = []
    tech_id_to_chapters = {}
    for r in tech_rows:
        tid = r["technique_id"]
        total = counts.get(tid, 1)
        base = tid[len("technique_"):]
        ch_ids = []
        for n in range(1, total + 1):
            cid = "chapter_%s_%d" % (base, n)
            ch_ids.append(cid)
            chapter_rows.append({
                "chapter_id": cid,
                "technique_id": tid,
                "volume_index": "1",
                "chapter_index": str(n),
                "display_name": chapter_display(r["display_name"], n, total),
                "sort_order": str(int(r["sort_order"]) + (n - 1) * 10),
            })
        tech_id_to_chapters[tid] = ch_ids

    item_rows, item_fields = read_rows(ITEM_CSV)
    for r in item_rows:
        iid = r["item_id"]
        tid = None
        if iid in NAMED_TECH_TO_ITEM.values():
            tid = [k for k, v in NAMED_TECH_TO_ITEM.items() if v == iid]
            tid = tid[0] if tid else None
        elif iid.startswith("item_book_"):
            tid = "technique_" + iid[len("item_book_"):]
        # 注意：必须原地改 r（DictReader 返回的即列表内对象），否则写回丢失改动。
        if tid is not None and tid in tech_id_to_chapters:
            r["content_chapter_ids"] = "|".join(tech_id_to_chapters[tid])

    def write_csv(path, fields, rows):
        with io.open(path, "w", encoding="utf-8-sig", newline="") as f:
            w = csv.DictWriter(f, fieldnames=fields)
            w.writeheader()
            for row in rows:
                w.writerow(row)

    write_csv(TECH_CSV, tech_fields, tech_out)
    write_csv(CHAPTER_CSV, ["chapter_id", "technique_id", "volume_index", "chapter_index", "display_name", "sort_order"], chapter_rows)
    write_csv(ITEM_CSV, item_fields, item_rows)

    with io.open(MANIFEST, "r", encoding="utf-8") as f:
        manifest = json.load(f)
    targets = {
        "res://data/tables/technique_definitions.csv": TECH_CSV,
        "res://data/tables/technique_chapters.csv": CHAPTER_CSV,
        "res://data/tables/item_definitions.csv": ITEM_CSV,
    }
    for entry in manifest["files"]:
        if entry["path"] in targets:
            entry["sha256"] = sha256_file(targets[entry["path"]])
    with io.open(MANIFEST, "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
        f.write("\n")

    dist = {}
    for c in counts.values():
        dist[c] = dist.get(c, 0) + 1
    print("W1 完成：")
    print("  功法总数:", len(counts))
    print("  章节档位分布:", dict(sorted(dist.items())))
    print("  章节总行数:", len(chapter_rows))
    print("  technique_definitions sha256:", sha256_file(TECH_CSV))
    print("  technique_chapters sha256:", sha256_file(CHAPTER_CSV))
    print("  item_definitions sha256:", sha256_file(ITEM_CSV))


if __name__ == "__main__":
    main()
