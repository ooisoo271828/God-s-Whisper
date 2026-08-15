# -*- coding: utf-8 -*-
"""W17 全功法书技能设计配置（A5 / I6）：142 本功法逐本绑定 1 个战斗技能。

- 保留所有 source_technique_id 为空的行（境界内置技能 / 基础掌击等），丢弃旧版绑定技能，
  按 technique_definitions 全量重生成 1 技能/功法。
- 类型分布（I6.1，按境界内比例）：damage 0.45 / heal 0.18 / buff 0.18 / control 0.12 / special 0.07。
- 道途倾向（I6.2）：优先给本道途主类型，再用"缺口最大类型"兜底，保证每境界分布达标。
- 数值梯度（I6.3）：按 technique_definitions.chapter_count 的 3/4/5 章档取对应区间。
- 包装（I6.4）：display_name = "<道途短名>·<类型标签>·<N重>"。

幂等：重跑产出完全一致（按 sort_order 稳定分配）。
"""
import csv
import io
import json
import os

ROOT = "E:/VibeCoding/God's Whisper"
TABLES = os.path.join(ROOT, "data", "tables")
MANIFEST = os.path.join(ROOT, "data", "data_manifest.json")
TECH_CSV = os.path.join(TABLES, "technique_definitions.csv")
SKILL_CSV = os.path.join(TABLES, "combat_skill_definitions.csv")

PATH_PRIMARY = {
    "path_taixu_sword": "damage",
    "path_qingmu_vitality": "heal",
    "path_xuanyue_body": "damage",
    "path_chixiao_flame": "damage",
    "path_liuyun_talisman": "control",
    "path_hanyuan_water": "heal",
}
PATH_SHORT = {
    "path_taixu_sword": "太虚",
    "path_qingmu_vitality": "青木",
    "path_xuanyue_body": "玄月",
    "path_chixiao_flame": "赤霄",
    "path_liuyun_talisman": "流云",
    "path_hanyuan_water": "寒渊",
}
TYPE_LABEL = {
    "damage": "攻伐",
    "heal": "回春",
    "buff": "加持",
    "control": "镇锁",
    "special": "玄机",
}
# 各类型比例（按境界内）
RATIOS = {"damage": 0.45, "heal": 0.18, "buff": 0.18, "control": 0.12, "special": 0.07}

# 数值区间 [min,max]：索引 0=3章 / 1=4章 / 2=5章
DAMAGE_MULT = [(100, 130), (140, 170), (180, 240)]
HEAL_MULT = [(120, 150), (160, 190), (200, 240)]
BUFF_AMOUNT = [(6, 10), (12, 16), (18, 24)]
CONTROL_TICKS = [(1, 2), (2, 3), (3, 4)]


def read_rows(path):
    with io.open(path, "r", encoding="utf-8-sig", newline="") as f:
        reader = csv.DictReader(f)
        return list(reader), reader.fieldnames


def pick(rng, lo, hi):
    """在 [lo,hi] 内按 rng 确定性取一个值。"""
    if hi <= lo:
        return lo
    return lo + (rng % (hi - lo + 1))


def assign_types(realm_techs):
    """返回 technique_id -> type，满足 RATIOS 分布（按 sort_order 顺序，优先道途主类型）。"""
    n = len(realm_techs)
    targets = {}
    for t, ratio in RATIOS.items():
        targets[t] = int(round(ratio * n))
    # 修正取整误差，补到 damage（最大头）。
    diff = n - sum(targets.values())
    targets["damage"] += diff
    counts = {t: 0 for t in RATIOS}
    result = {}
    for tech in realm_techs:
        tid = tech["technique_id"]
        path = tech["compatible_path_ids"].split("|")[0] if tech["compatible_path_ids"] else ""
        prefer = PATH_PRIMARY.get(path, "damage")
        assigned = None
        if counts[prefer] < targets[prefer]:
            assigned = prefer
        else:
            # 缺口最大的类型（差距 = target - count），并列取 damage。
            best = None
            best_def = -1
            for t in RATIOS:
                d = targets[t] - counts[t]
                if d > best_def or (d == best_def and t == "damage"):
                    best_def = d
                    best = t
            assigned = best
        counts[assigned] += 1
        result[tid] = assigned
    return result


def main():
    tech_rows, _ = read_rows(TECH_CSV)
    skill_rows, skill_fields = read_rows(SKILL_CSV)

    # 保留非绑定技能（realm 内置 / 基础掌击）。
    kept = [r for r in skill_rows if not r.get("source_technique_id", "")]
    generated = []

    # 按境界分组（realm 决定分布）。
    by_realm = {}
    for t in tech_rows:
        by_realm.setdefault(t["realm_id"], []).append(t)
    for realm, techs in by_realm.items():
        techs_sorted = sorted(techs, key=lambda x: int(x["sort_order"]))
        type_map = assign_types(techs_sorted)
        for idx, tech in enumerate(techs_sorted):
            tid = tech["technique_id"]
            base = tid[len("technique_"):]
            skill_id = "skill_" + base
            ch = int(tech["chapter_count"])
            tier = 2 if ch >= 5 else (1 if ch >= 4 else 0)
            stype = type_map[tid]
            path = tech["compatible_path_ids"].split("|")[0] if tech["compatible_path_ids"] else ""
            short = PATH_SHORT.get(path, "玄")
            rng = int(tech["sort_order"])
            display = "%s·%s·%d重" % (short, TYPE_LABEL[stype], ch)

            skill_kind = "active"
            effect_type = stype
            mana_cost = 0
            cooldown_ticks = 0
            priority = 0
            mult_percent = 0
            control_ticks = 0
            buff_type = ""
            buff_amount = 0
            buff_ticks = 0
            retreat_success_percent = 0

            if stype == "damage":
                lo, hi = DAMAGE_MULT[tier]
                mult_percent = pick(rng, lo, hi)
                mana_cost = pick(rng, 8, 15) + tier
                cooldown_ticks = pick(rng, 1, 6)
                priority = 30 + tier * 10
            elif stype == "heal":
                lo, hi = HEAL_MULT[tier]
                mult_percent = pick(rng, lo, hi)
                mana_cost = pick(rng, 5, 10) + tier
                cooldown_ticks = pick(rng, 3, 6)
                priority = 25 + tier * 10
            elif stype == "buff":
                lo, hi = BUFF_AMOUNT[tier]
                buff_amount = pick(rng, lo, hi)
                buff_type = "defense_flat" if rng % 2 == 0 else "damage_reduction"
                buff_ticks = pick(rng, 30, 60)
                mana_cost = pick(rng, 4, 8) + tier
                cooldown_ticks = pick(rng, 3, 6)
                priority = 20 + tier * 10
            elif stype == "control":
                lo, hi = CONTROL_TICKS[tier]
                control_ticks = pick(rng, lo, hi)
                mana_cost = pick(rng, 6, 12) + tier
                cooldown_ticks = pick(rng, 4, 8)
                priority = 22 + tier * 10
            else:  # special
                sub = rng % 3
                if sub == 0:  # 反击/吸血 → 近似为伤害
                    lo, hi = DAMAGE_MULT[tier]
                    mult_percent = pick(rng, lo, hi)
                    mana_cost = pick(rng, 5, 10) + tier
                    cooldown_ticks = pick(rng, 3, 6)
                    priority = 28 + tier * 10
                elif sub == 1:  # 护盾 → 增益
                    lo, hi = BUFF_AMOUNT[tier]
                    buff_amount = pick(rng, lo, hi)
                    buff_type = "defense_flat"
                    buff_ticks = pick(rng, 30, 60)
                    mana_cost = pick(rng, 5, 9) + tier
                    cooldown_ticks = pick(rng, 3, 6)
                    priority = 26 + tier * 10
                else:  # 位移 → 撤退
                    effect_type = "retreat"
                    retreat_success_percent = pick(rng, 30, 50)
                    mana_cost = pick(rng, 4, 8)
                    cooldown_ticks = pick(rng, 4, 8)
                    priority = 24 + tier * 10

            generated.append({
                "skill_id": skill_id,
                "display_name": display,
                "skill_kind": skill_kind,
                "effect_type": effect_type,
                "mana_cost": str(mana_cost),
                "cooldown_ticks": str(cooldown_ticks),
                "priority": str(priority),
                "mult_percent": str(mult_percent),
                "control_ticks": str(control_ticks),
                "buff_type": buff_type,
                "buff_amount": str(buff_amount),
                "buff_ticks": str(buff_ticks),
                "unlock_realm_id": tech["realm_id"],
                "source_technique_id": tid,
                "retreat_success_percent": str(retreat_success_percent),
                "sort_order": str(100 + idx),
            })

    out = kept + generated
    out.sort(key=lambda r: (int(r.get("sort_order", 0)), r["skill_id"]))

    with io.open(SKILL_CSV, "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=skill_fields)
        w.writeheader()
        for row in out:
            w.writerow(row)

    import hashlib
    def sha256_file(path):
        h = hashlib.sha256()
        with io.open(path, "rb") as f:
            for chunk in iter(lambda: f.read(65536), b""):
                h.update(chunk)
        return h.hexdigest()

    with io.open(MANIFEST, "r", encoding="utf-8") as f:
        manifest = json.load(f)
    for entry in manifest["files"]:
        if entry["path"] == "res://data/tables/combat_skill_definitions.csv":
            entry["sha256"] = sha256_file(SKILL_CSV)
    with io.open(MANIFEST, "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
        f.write("\n")

    # 分布统计
    dist = {}
    for r in generated:
        dist[r["effect_type"]] = dist.get(r["effect_type"], 0) + 1
    print("W17 技能绑定完成：保留非绑定技能 %d，新生成 %d（=功法数）。" % (len(kept), len(generated)))
    print("  类型分布:", dict(sorted(dist.items())))
    print("  combat_skill_definitions sha256=%s" % sha256_file(SKILL_CSV))


if __name__ == "__main__":
    main()
