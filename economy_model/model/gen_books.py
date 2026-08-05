# -*- coding: utf-8 -*-
# 生成功法书册表：同名多阶展开为多册，覆盖模式分布（单级最多、4级最少）
import csv, os

# 道途：上限阶位（1=胎息,2=练气,3=筑基,4=紫府）
# 每道途的功法系列设计：[系列名, 覆盖阶位元组, 风格词根]
PATHS = {
    "path_taixu_sword": ("太虚剑途", 4, [
        # 单级（各阶位独有）：8 本
        ("碎星剑诀", (1,)), ("拔剑术", (1,)),
        ("破军剑诀", (2,)), ("御剑术", (2,)),
        ("天罡剑气", (3,)), ("万剑归宗残篇", (3,)),
        ("太虚斩仙剑", (4,)), ("剑心通明", (4,)),
        # 2级连续：3 系列
        ("流云剑法", (1, 2)), ("北斗剑阵", (2, 3)), ("诛仙剑诀", (3, 4)),
        # 3级连续：2 系列
        ("青冥剑典", (1, 2, 3)), ("太虚剑典", (2, 3, 4)),
        # 4级全覆：1 系列（镇派）
        ("万剑归宗", (1, 2, 3, 4)),
    ]),
    "path_qingmu_vitality": ("青木生机途", 4, [
        ("长春诀", (1,)), ("回春术", (1,)),
        ("灵木诀", (2,)), ("青藤缠", (2,)),
        ("生生不息", (3,)), ("枯木逢春", (3,)),
        ("万象生机", (4,)), ("自然之道", (4,)),
        ("春木功", (1, 2)), ("长青功", (2, 3)), ("九转还阳功", (3, 4)),
        ("青木长生典", (1, 2, 3)), ("太乙青木诀", (2, 3, 4)),
        ("造化生机经", (1, 2, 3, 4)),
    ]),
    "path_xuanyue_body": ("玄岳炼体途", 3, [
        ("玄铁身", (1,)), ("磐石功", (1,)),
        ("金刚不坏", (2,)), ("镇岳诀", (2,)),
        ("龙象般若功", (3,)), ("不灭金身", (3,)),
        ("厚土功", (1, 2)), ("玄岳功", (2, 3)),
        ("镇岳圣体典", (1, 2, 3)),
    ]),
    "path_chixiao_fire": ("赤霄御火途", 3, [
        ("引火诀", (1,)), ("赤炎掌", (1,)),
        ("焚天诀", (2,)), ("离火罩", (2,)),
        ("烈阳真火", (3,)), ("火德真身", (3,)),
        ("炎阳功", (1, 2)), ("赤霄功", (2, 3)),
        ("焚天圣火典", (1, 2, 3)),
    ]),
    "path_liuyun_talisman": ("流云符箓途", 2, [
        ("云纹符", (1,)), ("灵箓诀", (1,)),
        ("镇符术", (2,)), ("流云符箓", (2,)),
        ("风云符法", (1, 2)),
    ]),
    "path_hanyuan_water": ("寒渊御水途", 2, [
        ("凝水诀", (1,)), ("寒潭功", (1,)),
        ("玄冰掌", (2,)), ("沧浪诀", (2,)),
        ("寒渊御水经", (1, 2)),
    ]),
}

REALMS = {1: "胎息", 2: "练气", 3: "筑基", 4: "紫府"}

rows = []
total_books = 0
for path_id, (path_name, max_rank, series) in PATHS.items():
    for sname, cov in series:
        # 展开：每个覆盖阶位一册
        for rank in cov:
            book_id = "%s_%s_r%d" % (path_id.replace("path_", ""), sname, rank)
            rows.append([path_id, path_name, book_id, "%s·%s" % (sname, REALMS[rank]), rank, REALMS[rank]])
            total_books += 1

os.makedirs("data/design", exist_ok=True)
with open("data/design/technique_books_design.csv", "w", encoding="utf-8", newline="") as f:
    w = csv.writer(f)
    w.writerow(["path_id", "path_name", "book_id", "book_name", "realm_rank", "realm_display"])
    w.writerows(rows)

print("功法书总册数:", total_books)
from collections import Counter
c = Counter(r[0] for r in rows)
for k, v in c.items():
    print(k, v)
