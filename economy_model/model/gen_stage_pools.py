# -*- coding: utf-8 -*-
# 生成阶段书库映射表：每道途每突破阶段的 10 本可选功法（突破需掌握 4-5 本）
import csv, os

PATHS = {
    "path_taixu_sword": ("太虚剑途", 4),
    "path_qingmu_vitality": ("青木生机途", 4),
    "path_xuanyue_body": ("玄岳炼体途", 3),
    "path_chixiao_fire": ("赤霄御火途", 3),
    "path_liuyun_talisman": ("流云符箓途", 2),
    "path_hanyuan_water": ("寒渊御水途", 2),
}
REALMS = {1: "胎息", 2: "练气", 3: "筑基", 4: "紫府"}

# 读功法书表
books = list(csv.DictReader(open('data/design/technique_books_design.csv', encoding='utf-8')))
book_by_path_rank = {}
for b in books:
    key = (b['path_id'], int(b['realm_rank']))
    book_by_path_rank.setdefault(key, []).append(b['book_name'])

# 共享功法
shared_by_rank = {}
for b in books:
    if b['path_id'] == 'shared':
        shared_by_rank.setdefault(int(b['realm_rank']), []).append(b['book_name'])

rows = []
for path_id, (path_name, max_rank) in PATHS.items():
    # 突破阶段：升练气(目标2)/升筑基(3)/升紫府(4)
    for target in range(2, max_rank + 1):
        stage_name = "升%s" % REALMS[target]
        # 书库 = 本道途该阶 6 本 + 共享该阶 4 本
        pool = book_by_path_rank.get((path_id, target), []) + shared_by_rank.get(target, [])
        for i, bname in enumerate(pool):
            rows.append([path_id, path_name, target, stage_name, i + 1, bname])

os.makedirs("data/design", exist_ok=True)
with open("data/design/stage_book_pools.csv", "w", encoding="utf-8", newline="") as f:
    w = csv.writer(f)
    w.writerow(["path_id", "path_name", "target_realm_rank", "stage_name", "pool_index", "book_name"])
    w.writerows(rows)

print("阶段书库映射总数:", len(rows))
# 每阶段书库规模
from collections import Counter
c = Counter((r[0], r[2]) for r in rows)
for k, v in sorted(c.items()):
    print(k, v)
