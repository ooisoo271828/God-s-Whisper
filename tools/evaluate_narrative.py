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
                    "combat_with_fatal_field": paired}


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
        print("用法: python tools/evaluate_narrative.py <dump.json> [--out <report.md>]")
        sys.exit(2)
    dump_path = sys.argv[1]
    out_path = None
    if "--out" in sys.argv:
        out_path = sys.argv[sys.argv.index("--out") + 1]
    dump = load_dump(dump_path)
    ev = dump["events"]
    sc_errors, sc_info = self_check(dump)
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
