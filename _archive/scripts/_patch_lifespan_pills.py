import io, os, hashlib, json

ROOT = "e:/VibeCoding/God's Whisper"

# ---- 1. item_definitions.csv : 新增 4 种寿元丹 ----
p_items = os.path.join(ROOT, "data/tables/item_definitions.csv")
with io.open(p_items, encoding="utf-8-sig", newline="") as f:
    lines = f.read().split("\n")
existing = set()
for ln in lines[1:]:
    if ln.strip():
        existing.add(ln.split(",")[0])
new_rows = [
    "item_lifespan_pill_ward,凡寿丹,lifespan_pill,true,99,0,,低阶寿元丹，服之增寿半载",
    "item_lifespan_pill_spirit,灵寿丹,lifespan_pill,true,99,0,,中阶寿元丹，服之增寿一载",
    "item_lifespan_pill_mystic,玄寿丹,lifespan_pill,true,99,0,,高阶寿元丹，服之增寿二载",
    "item_lifespan_pill_immortal,仙寿丹,lifespan_pill,true,99,0,,仙阶寿元丹，服之增寿三载",
]
added_items = 0
for r in new_rows:
    if r.split(",")[0] not in existing:
        lines.append(r)
        added_items += 1
while lines and lines[-1].strip() == "":
    lines.pop()
lines.append("")
with io.open(p_items, "w", encoding="utf-8-sig", newline="") as f:
    f.write("\n".join(lines))

# ---- 2. node_drop_pools.csv : 按节点 tier 投放寿元丹 ----
p_pools = os.path.join(ROOT, "data/tables/node_drop_pools.csv")
with io.open(p_pools, encoding="utf-8-sig", newline="") as f:
    pools = f.read().split("\n")
tier_map = {
    "resource_c_vein": "ward", "resource_c_herb": "ward",
    "challenge_c_beast": "ward", "challenge_c_ruin": "ward",
    "resource_b_lair": "spirit", "resource_b_vault": "spirit",
    "challenge_b_beast": "spirit", "challenge_b_ruin": "spirit",
    "resource_a_eye": "mystic", "resource_a_meteor": "mystic",
    "challenge_a_beast": "mystic", "challenge_a_ruin": "mystic",
}
pool_last = {}
for i, ln in enumerate(pools):
    if i == 0 or not ln.strip():
        continue
    pool_last[ln.split(",")[0]] = i

def block(pid, tier):
    if tier == "ward":
        return ["%s_uncommon_lifespan_ward,uncommon,item,item_lifespan_pill_ward,1,1,0,0.10" % pid]
    if tier == "spirit":
        return ["%s_uncommon_lifespan_spirit,uncommon,item,item_lifespan_pill_spirit,1,1,0,0.10" % pid]
    # mystic + immortal (A tier)
    return [
        "%s_uncommon_lifespan_mystic,uncommon,item,item_lifespan_pill_mystic,1,1,0,0.08" % pid,
        "%s_rare_lifespan_immortal,rare,item,item_lifespan_pill_immortal,1,1,0,0.04" % pid,
    ]

inserts = []
for pid, tier in tier_map.items():
    if pid in pool_last:
        inserts.append((pool_last[pid], block(pid, tier)))
inserts.sort(key=lambda x: x[0])
offset = 0
for idx, blk in inserts:
    for bl in blk:
        pools.insert(idx + 1 + offset, bl)
        offset += 1
while pools and pools[-1].strip() == "":
    pools.pop()
pools.append("")
with io.open(p_pools, "w", encoding="utf-8-sig", newline="") as f:
    f.write("\n".join(pools))

# ---- 3. 同步 data_manifest.json 的 sha256 ----
p_manifest = os.path.join(ROOT, "data/data_manifest.json")
with io.open(p_manifest, encoding="utf-8-sig") as f:
    manifest = json.load(f)
def sha256_file(p):
    with io.open(p, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()
changed = []
for entry in manifest["files"]:
    if entry["id"] in ("item_definitions", "node_drop_pools"):
        full = os.path.join(ROOT, entry["path"].replace("res://", ""))
        entry["sha256"] = sha256_file(full)
        changed.append(entry["id"])
with io.open(p_manifest, "w", encoding="utf-8-sig") as f:
    json.dump(manifest, f, ensure_ascii=False, indent=2)

print("added_item_rows=%d" % added_items)
print("pools_inserted_pools=%d" % len(inserts))
print("manifest_updated=%s" % changed)
