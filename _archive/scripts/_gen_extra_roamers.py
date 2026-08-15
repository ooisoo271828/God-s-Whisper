#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""C3 人口扩容：40 → 60。从 32 个非焦点角色克隆 20 个散修副本，
初始驻留各宏格酒馆（与 C1 聚集协同），organization 清空（散修，不动组织成员校验）。
幂等：按 character_id 后缀存在性跳过。写入后需同步 data_manifest.json sha256。"""
import json
import os

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCENE = os.path.join(BASE, "data", "scenarios", "m1_default.json")

with open(SCENE, encoding="utf-8-sig") as f:
    d = json.load(f)

existing_ids = {c["character_id"] for c in d["characters"]}
taverns = [l for l in d["locations"] if l.get("location_type") == "tavern"]
nonfocus = [c for c in d["characters"] if not c.get("is_focus_character")]

added = 0
for i in range(20):
    src = nonfocus[i % len(nonfocus)]
    cid = "%s_ext%d" % (src["character_id"], i + 1)
    if cid in existing_ids:
        continue  # 幂等
    t = taverns[i % len(taverns)]
    clone = json.loads(json.dumps(src, ensure_ascii=False))
    clone["character_id"] = cid
    clone["display_name"] = "%s·游%d" % (src.get("display_name", "散修"), i + 1)
    clone["birth_year_offset"] = int(src.get("birth_year_offset", -100)) - (i + 1) * 3
    clone["cell_id"] = t["cell_id"]
    clone["location_id"] = t["location_id"]
    clone["is_focus_character"] = False
    clone.pop("organization_id", None)  # 散修
    d["characters"].append(clone)
    existing_ids.add(cid)
    added += 1

with open(SCENE, "w", encoding="utf-8-sig") as f:
    json.dump(d, f, ensure_ascii=False, indent=2)
print("added roamers:", added, "total characters:", len(d["characters"]))
