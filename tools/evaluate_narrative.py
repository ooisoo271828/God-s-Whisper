#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""叙事评估探针：从事件流落盘 JSON 计算《世界表现评估新标准》16 维指标，输出 Markdown 报告。
依据：Docs/20_当前阶段/方案_世界表现评估新标准_2026-08-14.md + P0 方案。
用法：python tools/evaluate_narrative.py <dump.json> [--out <report.md>]

已知工程事实（2026-08-14 实测）：
- direct_cause_event_ids 接线率 = 0（字段存在但事件产生方未填充）
  → 因果链改用"语义配对"重建：combat_resolved.fatal_runtime_ids 指认死者、
    actor_ids 为幸存者（凶手）、source_command_id 关联同场战斗。
- event_id 非连续（事件库有容量管理，只保留叙事价值事件）→ 自测口径=升序+无重复。
"""
import json
import os
import re
import sys
from collections import Counter, defaultdict

# ---- 系统噪音事件（探针忽略，不计入叙事指标） ----
SYSTEM_EVENT_PREFIXES = (
    "simulation_", "month_", "time_advanced", "world_", "character_jobs_",
    "character_planning_batch_", "item_scent_", "organization_wage_",
    "territory_production_", "organization_task_response_",
    "organization_task_stance_", "simulation_paused",
)

# ---- 叙事事件分类（用于冲突多样性/故事线） ----
NARRATIVE_CATEGORY = {
    "combat_initiated": "战斗",
    "combat_resolved": "战斗",
    "character_died": "死亡",
    "character_joined_organization": "入宗",
    "character_recruited_to_organization": "招募",
    "realm_breakthrough": "突破",
    "substage_breakthrough": "突破",
    "wilderness_challenge_resolved": "挑战",
    "organization_founded": "立宗",
    "organization_dissolved": "覆灭",
    "organization_territory_gained": "领地",
    "territory_war_declared": "战争",
    "organization_territory_lost": "战争",
    "organization_territory_gained": "战争",
    "territory_war_won": "战争",
    "territory_war_defended": "战争",
    "trade_concluded": "交易",
    "recruitment_batch_completed": "补员",
    "organization_task_published": "宗门任务",
    "organization_decision_activated": "宗门决议",
    "organization_recruit_gift_donated": "贡礼",
    "organization_shop_purchase_completed": "交易",
}


def category_of(e):
    """事件分类；cultivation_progression_resolved 按 result_code 细分。"""
    et = e["event_type"]
    if et == "cultivation_progression_resolved":
        rc = e.get("result_code", "")
        if "realm" in rc or "substage" in rc or "breakthrough" in rc:
            return "突破"
        if "mastered" in rc or "chapter" in rc:
            return "研习"
        if "written" in rc or "manual" in rc:
            return "著作"
        return "修炼"
    return NARRATIVE_CATEGORY.get(et, "其他")


def is_system(e):
    return e["event_type"].startswith(SYSTEM_EVENT_PREFIXES)


def load_dump(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


# ================= 自测 =================
def self_check(dump):
    errors = []
    ev = dump["events"]
    if not ev:
        errors.append("事件数为 0")
    ids = [e["event_id"] for e in ev]
    if ids != sorted(ids):
        errors.append("事件未按 event_id 升序")
    if len(set(ids)) != len(ids):
        errors.append("存在重复 event_id")
    # actor 引用闭包（允许 0 角色 id 的系统事件）
    actor_ids = set()
    for e in ev:
        for a in e.get("actor_ids", []):
            if a > 0:
                actor_ids.add(a)
    # 关键叙事类型覆盖
    narrative_types = {e["event_type"] for e in ev if not is_system(e)}
    key_types = ["combat_resolved", "character_died"]
    for kt in key_types:
        if kt not in narrative_types:
            errors.append("关键事件类型缺失: %s" % kt)
    # 语义配对可用性：combat_resolved 应能指认死者
    resolved = [e for e in ev if e["event_type"] == "combat_resolved"]
    paired = sum(1 for e in resolved if e.get("structured_payload", {}).get("fatal_runtime_ids") is not None)
    # ===== 归因硬校验（2026-08-15 评估流程升级）=====
    # ① recruit：actor=招募者，被招募者在 payload.character_runtime_id，二者不得相同——382 误读事故的防回归。
    #    （joined 事件的 actor=加入者本人，语义正常，不校验）
    for e in ev:
        et = e["event_type"]
        if et != "character_recruited_to_organization":
            continue
        cid = int(e.get("structured_payload", {}).get("character_runtime_id", 0))
        if cid > 0 and cid in e.get("actor_ids", []):
            errors.append("归因异常：recruit 事件 actor=%s 含被招募者 %d（actor 应为招募者，主体在 payload）" % (e["actor_ids"], cid))
    # ② 宗门级事件 actor 必须是宗门 id 而非角色 id：用"宗门 id 集合"校验——
    #    宗门 id 通常 ≥ 角色 id 区间的后续分配，这里用"该 id 从未作为角色 actor 出现"反查成本高；
    #    简化硬校验：宗门级事件的 actor 若出现在"角色专属事件"（cultivation/character_died）的 actor 中，判为归因污染。
    char_actor_ids = set()
    for e in ev:
        if e["event_type"] in ("cultivation_progression_resolved", "character_died", "wilderness_challenge_resolved"):
            for a in e.get("actor_ids", []):
                if a > 0:
                    char_actor_ids.add(a)
    for e in ev:
        if e["event_type"] not in ORG_LEVEL_EVENT_TYPES:
            continue
        for a in e.get("actor_ids", []):
            if a in char_actor_ids:
                errors.append("归因异常：宗门级事件 %s 的 actor=%d 也是角色 actor（宗门 id 与角色 id 混用）" % (e["event_type"], a))
    return errors, {"events": len(ev), "actor_ids": len(actor_ids), "combat_resolved": len(resolved),
                    "combat_with_fatal_field": paired, "combat_initiated": len([e for e in ev if e["event_type"] == "combat_initiated"])}


# ================= 事件语义主体 =================
# 2026-08-15 修正（评估流程升级）：actor_ids 语义因事件类型而异，必须按"语义主体"归因。
# ① 宗门级事件（战争/领地/商店/排名）actor=宗门 id（非角色）→ 角色故事线中排除；
# ② recruit/joined 的 actor=招募者/加入者、被招募者在 payload.character_runtime_id；
# ③ combat_resolved actor=幸存者（凶手）、fatal_runtime_ids=死者。
# 硬校验：宗门级事件 actor 若解析为角色 id，或 recruit actor==被招募者，自测即失败。
ORG_LEVEL_EVENT_TYPES = {
    "territory_war_declared", "territory_war_won", "territory_war_defended",
    "organization_territory_gained", "organization_territory_lost", "war_contribution_ranking",
    "organization_shop_listing_created", "organization_shop_purchase_completed",
}


def event_subjects(e):
    """返回事件的故事主体角色 id 列表（谁的人生被这件事改变）。宗门级事件返回空（不归因角色）。"""
    et = e["event_type"]
    if et in ORG_LEVEL_EVENT_TYPES:
        return []
    p = e.get("structured_payload", {})
    if et == "character_recruited_to_organization":
        cid = p.get("character_runtime_id", 0)
        return [int(cid)] if cid else []
    if et == "character_joined_organization":
        cid = p.get("character_runtime_id", 0)
        return [int(cid)] if cid else []
    if et == "character_died":
        return [a for a in e.get("actor_ids", []) if a > 0]
    if et == "combat_resolved":
        subjects = [a for a in e.get("actor_ids", []) if a > 0]
        for f in (p.get("fatal_runtime_ids", []) or []):
            subjects.append(int(f))
        return subjects
    # 其余角色级事件：actor 即角色（organization_founded=创始人、organization_dissolved=受影响成员、
    # task/issue/decision=执行者、cultivation/challenge=本人 等）
    return [a for a in e.get("actor_ids", []) if a > 0]


# ================= 战斗配对表（v2 新增：combat_initiated ↔ combat_resolved 按 combat_runtime_id 配对） =================
# 动机金钥匙：combat_initiated.payload.reason（plunder/vengeance/conflict）+ attacker/target；
# 结果：combat_resolved.payload.winner_runtime_id / fatal_runtime_ids / loot_results（掠夺闭环唯一证据字段）。
def build_combat_table(ev):
    init_by_cid, res_by_cid = {}, {}
    for e in ev:
        p = e.get("structured_payload", {})
        if e["event_type"] == "combat_initiated":
            cid = p.get("combat_runtime_id")
            if cid is None:
                continue
            init_by_cid[cid] = {
                "event_id": e["event_id"], "tick": e.get("world_tick", 0),
                "attacker": p.get("attacker_runtime_id", 0), "target": p.get("target_runtime_id", 0),
                "reason": p.get("reason", "?"),
            }
        elif e["event_type"] == "combat_resolved":
            cid = p.get("combat_runtime_id")
            if cid is None:
                continue
            res_by_cid[cid] = {
                "event_id": e["event_id"], "tick": e.get("world_tick", 0),
                "winner": p.get("winner_runtime_id", 0),
                "fatal": p.get("fatal_runtime_ids", []) or [],
                "loot": p.get("loot_results", []) or [],
            }
    table = []
    for cid in init_by_cid:
        row = dict(init_by_cid[cid])
        row["combat_runtime_id"] = cid
        if cid in res_by_cid:
            row.update(res_by_cid[cid])
            row["resolved"] = True
        else:
            row["resolved"] = False
        table.append(row)
    table.sort(key=lambda r: (r["tick"], r["event_id"]))
    return table


# ================= 动机分析 + 掠夺闭环校验（v2 新增） =================
def motivation_analysis(combat_table):
    m = {}
    # ① 发起动机分布（attacker 侧）
    init_reason = Counter()
    attacker_reason = Counter()   # (reason, attacker)
    target_reason = Counter()     # (reason, target)
    for r in combat_table:
        init_reason[r["reason"]] += 1
        attacker_reason[(r["reason"], r["attacker"])] += 1
        target_reason[(r["reason"], r["target"])] += 1
    m["initiated_by_reason"] = dict(init_reason)
    # ② 主动攻击 vs 被攻击：按角色聚合（谁爱主动打人、谁老挨打）
    m["active_attackers"] = {}
    m["most_targeted"] = {}
    for (reason, cid), n in attacker_reason.items():
        m["active_attackers"].setdefault(cid, {})[reason] = n
    for (reason, cid), n in target_reason.items():
        m["most_targeted"].setdefault(cid, {})[reason] = n
    # ③ 复仇方向校验：reason=vengeance 时 attacker 是否为"被害方"（即 attacker 此前曾被 target 夺物/被 target 击杀，或其亲友被杀）
    #    事件流无 hatred_entries，用可观测代理：attacker 此前是否被 target 击败/夺物过，或与 target 的死者有同场交集。
    #    输出"不可验证"（标注待验证），不强行断言。
    veng_rows = [r for r in combat_table if r["reason"] == "vengeance"]
    m["vengeance_count"] = len(veng_rows)
    # ④ 掠夺闭环：winner 是否得物（loot_results.gained_ids 非空）；winner==attacker 才闭环
    plunder_rows = [r for r in combat_table if r["reason"] == "plunder" and r.get("resolved")]
    won_with_loot = 0
    for r in plunder_rows:
        gained = []
        for lt in r["loot"]:
            gained += lt.get("gained_ids", []) or []
        if gained:
            won_with_loot += 1
    m["plunder_resolved"] = len(plunder_rows)
    m["plunder_won_with_loot"] = won_with_loot
    # 击杀死亡统计（按 reason）
    death_by_reason = Counter()
    for r in combat_table:
        if r.get("resolved") and r["fatal"]:
            death_by_reason[r["reason"]] += len(r["fatal"])
    m["fatal_by_reason"] = dict(death_by_reason)
    return m


# ================= 个体命运矩阵（v2 新增：视野放大到更多个体） =================
def fate_matrix(ev, combat_table):
    fate = defaultdict(lambda: {
        "combat_as_attacker": 0, "combat_as_target": 0,
        "attack_by_reason": Counter(), "targeted_by_reason": Counter(),
        "kills": 0, "combat_deaths": 0, "total_deaths": 0, "death_causes": Counter(),
        "loot_gained": 0, "loot_lost": 0,
        "joined_org": 0, "recruited": 0, "founded_org": 0, "org_dissolved": 0,
        "narrative_events": 0, "event_types": Counter(),
        "died": False,
    })
    # 战斗维度
    for r in combat_table:
        a, t = r["attacker"], r["target"]
        fate[a]["combat_as_attacker"] += 1
        fate[a]["attack_by_reason"][r["reason"]] += 1
        fate[t]["combat_as_target"] += 1
        fate[t]["targeted_by_reason"][r["reason"]] += 1
        if not r.get("resolved"):
            continue
        # 致命归属 = winner（胜利者），不是 attacker（发起者可能战败被杀，如复仇者反被杀）
        killer_id = r.get("winner") or a
        for f in r["fatal"]:
            fate[killer_id]["kills"] += 1
            fate[f]["combat_deaths"] += 1
        for lt in r["loot"]:
            wid, lid = lt.get("winner_id", 0), lt.get("loser_id", 0)
            gained = lt.get("gained_ids", []) or []
            if wid:
                fate[wid]["loot_gained"] += len(gained)
            if lid:
                fate[lid]["loot_lost"] += len(gained)
    # 叙事事件 + 死亡 + 组织维度（语义主体归因，宗门级事件排除）
    narrative = [e for e in ev if not is_system(e)]
    for e in narrative:
        subjects = event_subjects(e)
        et = e["event_type"]
        p = e.get("structured_payload", {})
        for a in subjects:
            fate[a]["narrative_events"] += 1
            fate[a]["event_types"][et] += 1
        if et == "character_died":
            cause = p.get("cause_code", "?")
            for a in subjects:
                fate[a]["died"] = True
                fate[a]["total_deaths"] += 1
                fate[a]["death_causes"][cause] += 1
        elif et == "character_joined_organization":
            for a in subjects:
                fate[a]["joined_org"] += 1
        elif et == "character_recruited_to_organization":
            for a in subjects:
                fate[a]["recruited"] += 1
        elif et == "organization_founded":
            for a in subjects:
                fate[a]["founded_org"] += 1
        elif et == "organization_dissolved":
            for a in subjects:
                fate[a]["org_dissolved"] += 1
    # 命运丰富度评分（供人工深度解析筛选）：主动战斗+击杀+被卷入+夺物+组织经历+事件类型多样性
    for cid, f in fate.items():
        f["fate_score"] = (
            f["combat_as_attacker"] * 2 + f["kills"] * 3 + f["combat_as_target"] * 1
            + f["loot_gained"] * 1 + (f["joined_org"] + f["recruited"]) * 1
            + f["founded_org"] * 5 + f["org_dissolved"] * 3 + len(f["event_types"]) * 1
            + f["total_deaths"] * 2
        )
    return fate


def fate_rank(fate, top_n=20):
    """命运丰富度 Top 名单，供深度解析。"""
    ranked = sorted(fate.items(), key=lambda kv: kv[1]["fate_score"], reverse=True)
    return ranked[:top_n]


def format_fate_report(dump, sc_errors, sc_info, combat_table, mot, fate, ranked):
    L = []
    A = L.append
    A("# 个体命运解析报告（事件流版 v2 升级）")
    A("")
    A("> 数据：seed=%s months=%s 事件流落盘" % (dump.get("seed"), dump.get("months")))
    A("> 依据：《叙事评估执行规范_v2》：动机/方向/掠夺/连带四层机制证据链")
    A("")
    A("## 0. 数据完整性自测")
    if sc_errors:
        for err in sc_errors:
            A("- ❌ %s" % err)
    else:
        A("- ✅ 事件 %d 条、actor %d 个" % (sc_info["events"], sc_info["actor_ids"]))
    A("- ℹ️ 战斗配对：combat_initiated %d → combat_resolved %d（配对 %d 场，未结算 %d 场）" % (
        sc_info["combat_initiated"], sc_info["combat_resolved"],
        sum(1 for r in combat_table if r.get("resolved")),
        sum(1 for r in combat_table if not r.get("resolved"))))
    A("")
    A("## 1. 战斗动机分布（combat_initiated.reason 硬证据）")
    A("- 发起动机：%s" % mot["initiated_by_reason"])
    A("- 死亡按动机：%s" % mot["fatal_by_reason"])
    A("- 掠夺闭环：plunder 战斗 %d 场，胜利且得物 %d 场（%.1f%%）——"
      "winner 得物（loot_results.gained_ids）为闭环唯一证据" % (
        mot["plunder_resolved"], mot["plunder_won_with_loot"],
        100.0 * mot["plunder_won_with_loot"] / max(1, mot["plunder_resolved"])))
    A("")
    A("## 2. 个体命运矩阵（Top %d by 命运丰富度）" % len(ranked))
    A("")
    A("| 角色 | 攻 | 被攻 | 杀 | 战死 | 夺物 | 被夺 | 入宗 | 被招 | 立宗 | 覆灭 | 事件数 | 类型数 | 死亡原因 |")
    A("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
    for cid, f in ranked:
        causes = "+".join("%s%d" % (c[:8], n) for c, n in f["death_causes"].most_common(2)) or "-"
        A("| %s | %d | %d | %d | %d | %d | %d | %d | %d | %d | %d | %d | %d | %s |" % (
            cid, f["combat_as_attacker"], f["combat_as_target"], f["kills"], f["combat_deaths"],
            f["loot_gained"], f["loot_lost"], f["joined_org"], f["recruited"],
            f["founded_org"], f["org_dissolved"], f["narrative_events"], len(f["event_types"]),
            causes))
    A("")
    A("## 3. 主动攻击画像（Top 10 攻击者 × 动机）")
    A("")
    A("| 角色 | plunder | vengeance | conflict | 合计 |")
    A("|---|---|---|---|---|")
    active = sorted(mot["active_attackers"].items(), key=lambda kv: sum(kv[1].values()), reverse=True)[:10]
    for cid, reasons in active:
        A("| %s | %d | %d | %d | %d |" % (cid, reasons.get("plunder", 0), reasons.get("vengeance", 0),
                                          reasons.get("conflict", 0), sum(reasons.values())))
    A("")
    A("## 4. 高频受害者画像（Top 10 被攻击 × 动机）")
    A("")
    A("| 角色 | plunder | vengeance | conflict | 合计 |")
    A("|---|---|---|---|---|")
    targeted = sorted(mot["most_targeted"].items(), key=lambda kv: sum(kv[1].values()), reverse=True)[:10]
    for cid, reasons in targeted:
        A("| %s | %d | %d | %d | %d |" % (cid, reasons.get("plunder", 0), reasons.get("vengeance", 0),
                                          reasons.get("conflict", 0), sum(reasons.values())))
    A("")
    A("## 5. 个体命运事件流（Top %d 角色完整侧写）" % min(5, len(ranked)))
    samples = build_story_samples_by_id(dump["events"], [cid for cid, _ in ranked[:5]])
    for s in samples:
        cid = s["actor"]
        A("")
        A("### 角色 %s（命运丰富度 %d）" % (cid, fate[cid]["fate_score"]))
        A("```")
        for t in s["timeline"]:
            A("  " + t)
        A("```")
    A("")
    return "\n".join(L) + "\n"


def build_story_samples_by_id(ev, actor_ids, max_timeline=80):
    """按指定角色 id 重建折叠故事线（语义主体归因）。"""
    narrative = [e for e in ev if not is_system(e)]
    actor_events = defaultdict(list)
    for e in narrative:
        for a in event_subjects(e):
            actor_events[a].append(e)
    out = []
    for cid in actor_ids:
        events = actor_events.get(cid, [])
        events.sort(key=lambda e: e["world_tick"])
        collapsed = []
        for e in events:
            label = _event_label(e)
            if collapsed and collapsed[-1][0] == label:
                collapsed[-1] = (label, collapsed[-1][1] + 1)
            else:
                collapsed.append((label, 1))
        seq = ["%s×%d" % (lab, n) if n > 1 else lab for lab, n in collapsed[:max_timeline]]
        out.append({"actor": cid, "event_count": len(events), "unique_steps": len(collapsed), "timeline": seq})
    return out


# ================= L1 个体 =================
def l1_individual(ev, narrative):
    m = {}
    # 1.3 行为丰富度：基于 actor 的叙事事件类型分布
    actor_types = defaultdict(Counter)
    for e in narrative:
        for a in event_subjects(e):
            actor_types[a][e["event_type"]] += 1
    if actor_types:
        types_per = [len(c) for c in actor_types.values()]
        m["avg_types_per_character"] = round(sum(types_per) / len(types_per), 2)
        m["max_types"] = max(types_per)
        m["sampled_characters"] = len(actor_types)
    else:
        m["avg_types_per_character"] = 0
        m["max_types"] = 0
        m["sampled_characters"] = 0
    # 全局 Top1 行为
    global_counts = Counter()
    for e in narrative:
        for a in event_subjects(e):
            global_counts[e["event_type"]] += 1
    m["global_distribution"] = dict(global_counts.most_common(8))
    if global_counts:
        top = global_counts.most_common(1)[0]
        m["top1_type"] = top[0]
        m["top1_ratio"] = round(top[1] / sum(global_counts.values()), 3)
    return m


# ================= L2 人际 =================
def l2_interpersonal(ev, narrative):
    m = {}
    # 2.2 冲突多样性：叙事事件按类别分布
    cat_counts = Counter(category_of(e) for e in narrative)
    m["category_distribution"] = dict(cat_counts.most_common())
    # 2.3 恩怨延续性：语义配对（combat_resolved → 凶手/死者；后续凶手是否再次卷入战斗）
    # combat_resolved: actor_ids=幸存者, fatal_runtime_ids=死者
    killers = defaultdict(int)  # 凶手 -> 击杀数
    victims = defaultdict(int)  # 死者 -> 被击杀数
    for e in ev:
        if e["event_type"] != "combat_resolved":
            continue
        payload = e.get("structured_payload", {})
        fatal = payload.get("fatal_runtime_ids", []) or []
        survivors = [a for a in e.get("actor_ids", []) if a > 0]
        for f in fatal:
            victims[int(f)] += 1
            if survivors:
                killers[int(survivors[0])] += 1
    m["killers"] = dict(killers)
    m["victims"] = dict(victims)
    # 复仇链：击杀者是否在后续事件中成为死者或被攻击
    vengeance = 0
    for killer, kills in killers.items():
        killer_died = victims.get(killer, 0)
        if killer_died > 0:
            vengeance += 1
    m["killer_eventually_died_count"] = vengeance
    m["total_killers"] = len(killers)
    # 2.1 关系网络：actor 共现图
    cooccur = defaultdict(set)
    for e in narrative:
        actors = [a for a in e.get("actor_ids", []) if a > 0]
        for i in range(len(actors)):
            for j in range(i + 1, len(actors)):
                cooccur[actors[i]].add(actors[j])
                cooccur[actors[j]].add(actors[i])
    m["relationship_network_size"] = len(cooccur)
    if cooccur:
        deg = [len(v) for v in cooccur.values()]
        m["avg_relationships"] = round(sum(deg) / len(deg), 2)
        # 连通分量（简化：BFS）
        visited = set()
        components = 0
        for node in cooccur:
            if node in visited:
                continue
            components += 1
            stack = [node]
            while stack:
                cur = stack.pop()
                if cur in visited:
                    continue
                visited.add(cur)
                stack.extend(cooccur[cur] - visited)
        m["connected_components"] = components
    return m


# ================= L3 群体 =================
def l3_organizations(ev, narrative):
    m = {}
    org_events = [e for e in ev if e["event_type"].startswith("organization_") or e["event_type"] == "territory_war_declared"]
    founded = sum(1 for e in org_events if e["event_type"] == "organization_founded")
    dissolved = sum(1 for e in org_events if e["event_type"] == "organization_dissolved")
    territory = sum(1 for e in ev if e["event_type"] == "organization_territory_gained")  # S3 后无战圈地已废，领地扩张=宣战胜 gained
    wars = sum(1 for e in ev if e["event_type"] in (
        "territory_war_declared", "territory_war_won", "territory_war_defended",
        "organization_territory_lost", "organization_territory_gained"))
    m["org_founded"] = founded
    m["org_dissolved"] = dissolved
    m["territory_claimed"] = territory
    m["war_events"] = wars
    return m


# ================= L4 剧场 =================
def l4_theater(ev, narrative):
    m = {}
    # 4.1 叙事多线：按事件语义主体归因（2026-08-15 修正：避免 recruit 事件把招募者当被招募者）
    actor_activity = Counter()
    for e in narrative:
        for a in event_subjects(e):
            actor_activity[a] += 1
    high_activity = [a for a, c in actor_activity.items() if c >= 3]
    m["storyline_anchors"] = len(high_activity)
    m["most_active_actors"] = [{"actor": a, "events": c} for a, c in actor_activity.most_common(6)]
    # 4.2 戏剧节奏：叙事事件按 20 等分桶（避免末 tick 溢出到第 11 桶的假象）
    if narrative:
        ticks = [e["world_tick"] for e in narrative]
        t_min, t_max = min(ticks), max(ticks)
        span = max(1, t_max - t_min)
        buckets = defaultdict(int)
        for e in narrative:
            year = min(19, (e["world_tick"] - t_min) * 20 // span)  # 20 桶
            buckets[year] += 1
        m["yearly_event_distribution"] = {int(k): v for k, v in sorted(buckets.items())}
        vals = list(buckets.values())
        mean = sum(vals) / len(vals)
        var = sum((v - mean) ** 2 for v in vals) / len(vals)
        m["tempo_variance"] = round(var, 1)
    return m


# ================= 话剧样本 =================
def _event_label(e):
    """单事件可读标签：类型 + 关键结果码（短）。"""
    p = e.get("structured_payload", {})
    et = e["event_type"]
    rc = e.get("result_code", "")
    if et == "cultivation_progression_resolved":
        if "mastered" in rc:
            return "掌握章节"
        if "written" in rc:
            return "著作功法"
        if "breakthrough" in rc or "realm" in rc:
            return "突破"
        return "修炼结算"
    if et == "combat_resolved":
        fatal = p.get("fatal_runtime_ids", [])
        return "战斗胜利(杀敌%d)" % len(fatal) if fatal else "战斗了结"
    if et == "character_died":
        return "死亡(因%s)" % p.get("cause_code", "?")
    if et == "character_joined_organization":
        return "主动入宗"
    if et == "character_recruited_to_organization":
        return "被招募入宗"
    if et == "organization_founded":
        return "立宗"
    if et == "organization_dissolved":
        return "宗门覆灭"
    if et == "territory_war_declared":
        return "宣战"
    if et == "trade_concluded":
        return "交易达成"
    if et == "wilderness_challenge_resolved":
        return "挑战完成"
    if et == "organization_task_published":
        return "宗门任务发布"
    if et == "organization_decision_activated":
        return "宗门决议"
    return et


def build_story_samples(ev, narrative, max_samples=3, max_timeline=60):
    """按事件语义主体聚合故事线（2026-08-15 修正 actor 归因），选事件最多的角色输出侧写；连续同类事件折叠计数。"""
    actor_events = defaultdict(list)
    for e in narrative:
        for a in event_subjects(e):
            actor_events[a].append(e)
    ranked = sorted(actor_events.items(), key=lambda kv: len(kv[1]), reverse=True)
    samples = []
    for actor, events in ranked[:max_samples]:
        events.sort(key=lambda e: e["world_tick"])
        collapsed = []
        for e in events:
            label = _event_label(e)
            if collapsed and collapsed[-1][0] == label:
                collapsed[-1] = (label, collapsed[-1][1] + 1)
            else:
                collapsed.append((label, 1))
        seq = ["%s×%d" % (lab, n) if n > 1 else lab for lab, n in collapsed[:max_timeline]]
        samples.append({
            "actor": actor,
            "event_count": len(events),
            "unique_steps": len(collapsed),
            "timeline": seq,
        })
    return samples


def format_report(dump, sc_errors, sc_info, metrics, samples):
    L = []
    A = L.append
    A("# 世界表现评估报告（事件流版）")
    A("")
    A("> 数据：seed=%s months=%s 事件流落盘" % (dump.get("seed"), dump.get("months")))
    A("> 依据：《方案_世界表现评估新标准_2026-08-14》L1-L4 框架")
    A("")
    A("## 0. 数据完整性自测")
    if sc_errors:
        for err in sc_errors:
            A("- ❌ %s" % err)
    else:
        A("- ✅ 事件 %d 条、actor %d 个、combat_resolved %d（含死者指认 %d）" % (
            sc_info["events"], sc_info["actor_ids"], sc_info["combat_resolved"], sc_info["combat_with_fatal_field"]))
    A("- ℹ️ 工程发现：`direct_cause_event_ids` 接线率=0（字段存在未填充）→ 因果链用语义配对重建")
    A("- ✅ **归因方法（2026-08-15 评估流程升级）**：`event_subjects()` 按事件语义主体归因——"
      "宗门级事件（战争/领地/商店/排名）actor 为宗门 id，不进入角色统计；recruit/joined 主体取 payload.character_runtime_id；"
      "combat_resolved 含死者。自测含归因硬校验（recruit actor≠被招募者、宗门级事件 actor 不得与角色 actor 混用）。")
    A("")
    A("## L1 个体表现层")
    l1 = metrics["l1"]
    A("- 采样角色 %d；人均叙事事件类型 **%.2f**（上限 %d）" % (
        l1["sampled_characters"], l1["avg_types_per_character"], l1["max_types"]))
    A("- Top1 行为：**%s** 占 %.1f%%" % (l1["top1_type"], 100 * l1["top1_ratio"]))
    A("- 行为分布：%s" % l1["global_distribution"])
    A("")
    A("## L2 人际交互层")
    l2 = metrics["l2"]
    A("- 冲突/交互分布：%s" % l2["category_distribution"])
    A("- 恩怨：击杀者 %d 人、死者 %d 人；**击杀者最终战死 %d 人**（复仇/因果闭环）" % (
        l2["total_killers"], len(l2["victims"]), l2["killer_eventually_died_count"]))
    A("- 关系网络：%d 节点、人均 %.2f 关系、%d 个连通分量" % (
        l2["relationship_network_size"], l2["avg_relationships"], l2["connected_components"]))
    A("")
    A("## L3 群体组织层")
    l3 = metrics["l3"]
    A("- 立宗 %d、覆灭 %d、领地扩张 %d、战争事件 %d" % (
        l3["org_founded"], l3["org_dissolved"], l3["territory_claimed"], l3["war_events"]))
    A("")
    A("## L4 整体剧场层")
    l4 = metrics["l4"]
    A("- 故事线锚点角色（≥3 次参与）%d 个；最活跃：%s" % (
        l4["storyline_anchors"], [str(x) for x in l4["most_active_actors"][:4]]))
    A("- 戏剧节奏：年度事件分布 %s（方差 %.1f）" % (l4["yearly_event_distribution"], l4["tempo_variance"]))
    A("")
    A("## 话剧样本（重点角色侧写）")
    for s in samples:
        A("")
        A("### 角色 %d（参与 %d 个叙事事件，%d 个不同阶段）" % (s["actor"], s["event_count"], s["unique_steps"]))
        A("```")
        for t in s["timeline"]:
            A("  " + t)
        A("```")
    A("")
    return "\n".join(L) + "\n"


def main():
    if len(sys.argv) < 2:
        print("用法: python tools/evaluate_narrative.py <dump.json> [--out <report.md>] [--fate]")
        sys.exit(2)
    dump_path = sys.argv[1]
    out_path = None
    fate_mode = "--fate" in sys.argv
    if "--out" in sys.argv:
        out_path = sys.argv[sys.argv.index("--out") + 1]
    dump = load_dump(dump_path)
    ev = dump["events"]
    sc_errors, sc_info = self_check(dump)
    if fate_mode:
        combat_table = build_combat_table(ev)
        mot = motivation_analysis(combat_table)
        fate = fate_matrix(ev, combat_table)
        ranked = fate_rank(fate, top_n=20)
        report = format_fate_report(dump, sc_errors, sc_info, combat_table, mot, fate, ranked)
    else:
        narrative = [e for e in ev if not is_system(e)]
        metrics = {
            "l1": l1_individual(ev, narrative),
            "l2": l2_interpersonal(ev, narrative),
            "l3": l3_organizations(ev, narrative),
            "l4": l4_theater(ev, narrative),
        }
        samples = build_story_samples(ev, narrative, max_samples=3)
        report = format_report(dump, sc_errors, sc_info, metrics, samples)
    if out_path:
        os.makedirs(os.path.dirname(out_path), exist_ok=True)
        with open(out_path, "w", encoding="utf-8") as f:
            f.write(report)
        print("报告已写出: %s" % out_path)
    else:
        print(report)


if __name__ == "__main__":
    main()
