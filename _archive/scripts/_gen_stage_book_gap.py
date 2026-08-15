import csv, io, os, hashlib, json

ROOT = r"E:\VibeCoding\God's Whisper"
POOLS = os.path.join(ROOT, "data/tables/stage_book_pool_entries.csv")
TECH = os.path.join(ROOT, "data/tables/technique_definitions.csv")
ITEM = os.path.join(ROOT, "data/tables/item_definitions.csv")
MANIFEST = os.path.join(ROOT, "data/data_manifest.json")

COLS = ["pool_id","path_id","target_realm_id","pool_index","book_item_id","technique_id","origin","sort_order"]

# Shared technique-id suffixes keyed by SOURCE realm (verified from existing pools):
#   source fetal_breath  (-> target qi_refining) : S2
#   source qi_refining   (-> target foundation)  : S3
#   source foundation    (-> target zifu)       : S4
SHARED = {
    "realm_fetal_breath": ["57078b7dde463d84","d76b60077e2badac","4401d5cc79969166","04020ed9bce2bdf7"],
    "realm_qi_refining":  ["423d15fa05fcf34b","152a2981629c4136","a9588aef92fe1ac5","49914d5f78c9e2a3"],
    "realm_foundation":   ["f2544a150cb40dfd","f290d7fcf4da7627","d6e313d321b1234d","4cd011f08ac22afa"],
}
SHARED_SET = {k: {"technique_b2_" + s for s in v} for k, v in SHARED.items()}

# (path, target_realm, source_realm, rnum)
COMBOS = [
    ("hanyuan_water",  "realm_foundation", "realm_qi_refining", 3),
    ("liuyun_talisman","realm_foundation", "realm_qi_refining", 3),
    ("hanyuan_water",  "realm_zifu",       "realm_foundation",  4),
    ("liuyun_talisman", "realm_zifu",       "realm_foundation",  4),
    ("chixiao_fire",   "realm_zifu",       "realm_foundation",  4),
    ("xuanyue_body",   "realm_zifu",       "realm_foundation",  4),
]
NEW_POOL_IDS = {"pool_b2_%s_r%d" % (p, r) for p, _, _, r in COMBOS}

def load(path):
    with io.open(path, encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))

tech = load(TECH)
item = load(ITEM)
item_ids = {r["item_id"] for r in item}

def find(path, source_realm):
    out = []
    for r in tech:
        if r["realm_id"] != source_realm:
            continue
        paths = r["compatible_path_ids"].split("|") if r["compatible_path_ids"] else []
        if path in paths:
            out.append(r["technique_id"])
    return out

existing = load(POOLS)
# strip any previously-appended rows for these pools (idempotent re-run)
base_rows = [row for row in existing if row["pool_id"] not in NEW_POOL_IDS]

new_rows = []
for path, target, source, rnum in COMBOS:
    pool_id = "pool_b2_%s_r%d" % (path, rnum)
    tids = find("path_" + path, source)
    shared_ids = SHARED_SET.get(source, set())
    path_spec = [t for t in tids if t not in shared_ids]
    shared = [t for t in tids if t in shared_ids]
    rows = []
    idx = 1
    for t in sorted(path_spec):
        hid = t.replace("technique_b2_", "")
        book = "item_book_b2_" + hid
        assert book in item_ids, "missing book %s for %s" % (book, t)
        rows.append([pool_id, "path_"+path, target, idx, book, t, "path", idx*10])
        idx += 1
    for t in sorted(shared):
        hid = t.replace("technique_b2_", "")
        book = "item_book_b2_" + hid
        assert book in item_ids, "missing book %s for %s" % (book, t)
        rows.append([pool_id, "path_"+path, target, idx, book, t, "shared", 70 + (idx-len(path_spec)-1)*10])
        idx += 1
    new_rows.extend(rows)
    print("POOL %s: %d rows (path=%d shared=%d)" % (pool_id, len(rows), len(path_spec), len(shared)))

# Rewrite whole file (base + new), preserving utf-8-sig BOM
with io.open(POOLS, "w", encoding="utf-8-sig", newline="") as f:
    w = csv.writer(f)
    w.writerow(COLS)
    for row in base_rows:
        w.writerow([row[c] for c in COLS])
    for r in new_rows:
        w.writerow(r)
print("WRITTEN %d base + %d new = %d rows" % (len(base_rows), len(new_rows), len(base_rows)+len(new_rows)))

# Recompute manifest sha256 for stage_book_pool_entries
with io.open(POOLS, "rb") as f:
    digest = hashlib.sha256(f.read()).hexdigest()
with io.open(MANIFEST, encoding="utf-8-sig") as f:
    manifest = json.load(f)
updated = False
for entry in manifest["files"]:
    if entry.get("id") == "stage_book_pool_entries":
        entry["sha256"] = digest
        updated = True
        break
assert updated, "stage_book_pool_entries not found in manifest"
with io.open(MANIFEST, "w", encoding="utf-8-sig") as f:
    json.dump(manifest, f, ensure_ascii=False, indent=2)
print("MANIFEST sha256 updated ->", digest)
