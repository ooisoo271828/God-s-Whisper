import csv, io, os

ROOT = r"E:\VibeCoding\God's Whisper"
TECH = os.path.join(ROOT, "data/tables/technique_definitions.csv")
ITEM = os.path.join(ROOT, "data/tables/item_definitions.csv")

def load(path):
    with io.open(path, encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))

tech = load(TECH)
item = load(ITEM)
item_ids = {r["item_id"] for r in item}

# reference: taixu at qi_refining (should be 6 path rows in existing pool)
def find(path, source_realm):
    out = []
    for r in tech:
        if r["realm_id"] != source_realm:
            continue
        paths = r["compatible_path_ids"].split("|") if r["compatible_path_ids"] else []
        if path in paths:
            out.append(r)
    return out

combos = [
    ("hanyuan_water", "realm_foundation", "realm_qi_refining"),
    ("liuyun_talisman", "realm_foundation", "realm_qi_refining"),
    ("hanyuan_water", "realm_zifu", "realm_foundation"),
    ("liuyun_talisman", "realm_zifu", "realm_foundation"),
    ("chixiao_fire", "realm_zifu", "realm_foundation"),
    ("xuanyue_body", "realm_zifu", "realm_foundation"),
]

print("== reference taixu qi_refining count:", len(find("path_taixu_sword", "realm_qi_refining")))
print("== reference qingmu qi_refining count:", len(find("path_qingmu_vitality", "realm_qi_refining")))
print()
for path, target, source in combos:
    ts = find("path_" + path, source)
    # split path-specific vs shared: a technique is "path-specific" if its id is not one of the 4 shared
    shared_ids = {"technique_b2_57078b7dde463d84","technique_b2_d76b60077e2badac",
                  "technique_b2_4401d5cc79969166","technique_b2_04020ed9bce2bdf7"}
    path_spec = [t for t in ts if t["technique_id"] not in shared_ids]
    print(f"{path} x {target}: total={len(ts)} path_specific={len(path_spec)}")
    for t in sorted(path_spec, key=lambda x: int(x.get("sort_order",0))):
        hid = t["technique_id"].replace("technique_b2_", "")
        book = "item_book_b2_" + hid
        ok = book in item_ids
        print(f"   {t['technique_id']} name={t['display_name']} book_ok={ok}")
