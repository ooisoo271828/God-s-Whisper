# -*- coding: utf-8 -*-
# 生成功法书册表 v2：本道途 6 本/阶 + 共享 4 本/阶 = 10 本/阶书库
import csv, os

# 道途：上限阶位 + 每阶单级功法（6 本/阶）
PATHS = {
    "path_taixu_sword": ("太虚剑途", 4, {
        1: ["碎星剑诀", "拔剑术", "刺剑式", "剑舞", "剑气斩", "观剑术"],
        2: ["破军剑诀", "御剑术", "裂空斩", "剑意冲霄", "万剑诀", "剑影步"],
        3: ["天罡剑气", "万剑归宗残篇", "剑域", "破甲剑", "灵剑护体", "剑气纵横"],
        4: ["太虚斩仙剑", "剑心通明", "太虚剑气", "斩道", "剑破苍穹", "无剑之境"],
    }),
    "path_qingmu_vitality": ("青木生机途", 4, {
        1: ["长春诀", "回春术", "草木诀", "藤蔓术", "生机引", "木灵诀"],
        2: ["灵木诀", "青藤缠", "木灵召唤", "生生诀", "枝叶结界", "春意诀"],
        3: ["生生不息", "枯木逢春", "灵木化形", "万物回春", "青木护体", "生机盎然"],
        4: ["万象生机", "自然之道", "生命之源", "造化生机", "天地回春", "不朽之意"],
    }),
    "path_xuanyue_body": ("玄岳炼体途", 3, {
        1: ["玄铁身", "磐石功", "石肤术", "铜皮功", "铁骨诀", "根基诀"],
        2: ["金刚不坏", "镇岳诀", "铁布衫", "玄岳身", "大力诀", "硬气功"],
        3: ["龙象般若功", "不灭金身", "镇岳神体", "金刚怒目", "万斤坠", "不坏金身"],
    }),
    "path_chixiao_fire": ("赤霄御火途", 3, {
        1: ["引火诀", "赤炎掌", "火球术", "燃木诀", "炽热诀", "火星诀"],
        2: ["焚天诀", "离火罩", "烈焰掌", "火灵诀", "焚风诀", "炎爆术"],
        3: ["烈阳真火", "火德真身", "焚天火海", "太阳真火", "烈焰焚天", "火神降临"],
    }),
    "path_liuyun_talisman": ("流云符箓途", 2, {
        1: ["云纹符", "灵箓诀", "定身符", "驱邪符", "聚灵符", "云步符"],
        2: ["镇符术", "流云符箓", "雷火符", "护身符", "遁地符", "天雷符"],
    }),
    "path_hanyuan_water": ("寒渊御水途", 2, {
        1: ["凝水诀", "寒潭功", "水箭术", "冰晶诀", "润物诀", "静水诀"],
        2: ["玄冰掌", "沧浪诀", "寒冰诀", "水龙吟", "冰封术", "怒涛诀"],
    }),
}

# 跨道途共享功法（4 本/阶，覆盖各阶）
SHARED = {
    1: ["基础吐纳法", "凝神诀", "聚灵术", "固本培元功"],
    2: ["五行拳", "御灵诀", "轻身术", "内息贯通法"],
    3: ["混元功", "天罡护体", "紫气东来", "阴阳调和功"],
    4: ["道韵参悟", "天地法相", "一气化三清", "大道归元"],
}

REALMS = {1: "胎息", 2: "练气", 3: "筑基", 4: "紫府"}

rows = []
# 本道途功法
for path_id, (path_name, max_rank, by_rank) in PATHS.items():
    for rank in range(1, max_rank + 1):
        for bname in by_rank[rank]:
            book_id = "%s_%s_r%d" % (path_id.replace("path_", ""), bname, rank)
            rows.append([path_id, path_name, book_id, "%s·%s" % (bname, REALMS[rank]), rank, REALMS[rank], "path"])
# 共享功法（跨道途）
for rank, names in SHARED.items():
    for bname in names:
        book_id = "shared_%s_r%d" % (bname, rank)
        rows.append(["shared", "通用功法", book_id, "%s·%s" % (bname, REALMS[rank]), rank, REALMS[rank], "shared"])

os.makedirs("data/design", exist_ok=True)
with open("data/design/technique_books_design.csv", "w", encoding="utf-8", newline="") as f:
    w = csv.writer(f)
    w.writerow(["path_id", "path_name", "book_id", "book_name", "realm_rank", "realm_display", "origin"])
    w.writerows(rows)

print("功法书总册数:", len(rows))
from collections import Counter
c = Counter(r[0] for r in rows)
for k, v in c.items():
    print(k, v)
# 每道途每阶本道途册数
for path_id, (path_name, max_rank, by_rank) in PATHS.items():
    for rank in range(1, max_rank + 1):
        print("%s %s阶: 本道途%d + 共享%d = %d" % (path_name, REALMS[rank], len(by_rank[rank]), len(SHARED[rank]), len(by_rank[rank]) + len(SHARED[rank])))
