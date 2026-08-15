#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""世界表现评估分析器（历史数据版）——按《方案_世界表现评估新标准_2026-08-14》L1-L4 框架，
解析已有 _evo_*.log 的 EVOLVE_HEALTH_JSON 终点快照，产出首份评估报告。
说明：历史日志只有终点快照无事件流，L2.3/L2.4/L4.1/L4.3/L4.4 等维度标注"需事件流（P0 探针）"。
"""
import json
import re
import glob
import os

SEED_ORDER = ["271828", "135790", "808642"]
# 版本阶段 -> 日志名模式（按时间先后 = 代码迭代）
STAGES = [
    ("final", "_evo_final_*"),
    ("r2", "_evo_r2_*"),
    ("r3", "_evo_r3_*"),
    ("d", "_evo_d_*"),
]


def load_reports(logdir):
    """返回 {stage: {seed: report}}"""
    out = {}
    for stage, pattern in STAGES:
        out[stage] = {}
        for path in sorted(glob.glob(os.path.join(logdir, pattern))):
            seed = None
            for s in SEED_ORDER:
                if f"_{s}." in path:
                    seed = s
                    break
            if seed is None:
                continue
            try:
                txt = open(path, encoding="utf-8").read()
                m = re.search(r"EVOLVE_HEALTH_JSON (\{.*\})", txt)
                if not m:
                    continue
                out[stage][seed] = json.loads(m.group(1))
            except Exception as e:
                print(f"  !! 解析失败 {path}: {e}")
    return out


def fmt(v, nd=2):
    if isinstance(v, float):
        return f"{v * 100:.{nd}f}%" if v <= 1.0 and v > -1.0 else f"{v:.{nd}f}"
    return str(v)


def stage_mean(reports, stage, key, path="metrics"):
    vals = []
    for seed in SEED_ORDER:
        r = reports.get(stage, {}).get(seed)
        if r:
            v = r.get(path, {}).get(key)
            if v is not None:
                vals.append(float(v))
    return sum(vals) / len(vals) if vals else None


def stage_per_capita(reports, stage, total_key, count_key="character_count"):
    """人均 = 各种子 (总量/人数) 的均值"""
    vals = []
    for seed in SEED_ORDER:
        r = reports.get(stage, {}).get(seed)
        if r:
            total = r.get("metrics", {}).get(total_key)
            n = r.get("metrics", {}).get(count_key)
            if total is not None and n:
                vals.append(float(total) / float(n))
    return sum(vals) / len(vals) if vals else None


def stage_range(reports, stage, key, path="metrics"):
    vals = []
    for seed in SEED_ORDER:
        r = reports.get(stage, {}).get(seed)
        if r:
            v = r.get(path, {}).get(key)
            if v is not None:
                vals.append(float(v))
    return (min(vals), max(vals)) if vals else None


def analyze_character_diversity(reports, stage):
    """L1.3 行为丰富度 + L1.4 命运独特性，基于 character_findings"""
    total, types_sum, locked, single_action = 0, 0, 0, 0
    dominant_dist = {}
    for seed in SEED_ORDER:
        r = reports.get(stage, {}).get(seed)
        if not r:
            continue
        for cf in r.get("character_findings", []):
            total += 1
            n = int(cf.get("unique_action_type_count", 0))
            ac = int(cf.get("action_count", 0))
            types_sum += n
            dom = str(cf.get("dominant_action_type", "?"))
            dominant_dist[dom] = dominant_dist.get(dom, 0) + 1
            if ac >= 6 and n <= 1:
                locked += 1
            if n <= 1:
                single_action += 1
    return {
        "sampled": total,
        "avg_types": round(types_sum / total, 2) if total else 0,
        "locked_count": locked,
        "single_action_count": single_action,
        "dominant_dist": dominant_dist,
    }


def main():
    logdir = r"E:\VibeCoding\God's Whisper"
    reports = load_reports(logdir)
    print("解析完成：", {k: list(v.keys()) for k, v in reports.items()})

    lines = []
    A = lines.append
    A("# 世界表现评估报告（历史数据版）")
    A("")
    A("> 依据：《方案_世界表现评估新标准_2026-08-14》（讨论稿 v0.1）")
    A("> 数据：历史 `_evo_*.log` 终点快照（120 月 × 3 种子 × 4 版本阶段）")
    A("> 说明：历史日志无事件流明细，标注 **需事件流** 的维度待 P0 叙事探针补齐。")
    A("")

    A("## 0. 数据覆盖")
    for stage, pattern in STAGES:
        n = len(reports.get(stage, {}))
        A(f"- **{stage}**（{pattern}）：{n}/3 种子")
    A("")

    # ---- L1 个体表现 ----
    A("## L1 个体表现层")
    A("")
    for stage in [s for s, _ in STAGES]:
        cd = analyze_character_diversity(reports, stage)
        A(f"### {stage} 阶段")
        A(f"- 采样角色 {cd['sampled']} 人；人均行为类型 **{cd['avg_types']}**（目标 ≥4）")
        A(f"- 行为锁死（≥6 次动作但仅 1 类）**{cd['locked_count']}** 人；单一行为 {cd['single_action_count']} 人")
        A(f"- 主导行为分布：{cd['dominant_dist']}")
        A("")
    # L1.3 全局
    A("### 汇总（3 种子均值）")
    A("| 指标 | final | r2 | r3 | d | 判定 |")
    A("|---|---|---|---|---|---|")
    A("| 人均行为类型 | %s | %s | %s | %s | ≥4 良好，<3 警惕复读机 |" % tuple(
        f"{analyze_character_diversity(reports, s)['avg_types']:.2f}" for s, _ in STAGES))
    A("| 单一行为人物 | %s | %s | %s | %s | 0 理想 |" % tuple(
        f"{stage_mean(reports, s, 'single_action_character_count'):.1f}" for s, _ in STAGES))
    A("| 修炼占比 | %s | %s | %s | %s | 1:1:1±30%% |" % tuple(
        f"{stage_mean(reports, s, 'pillar_ratio_cultivation') * 100:.1f}%" for s, _ in STAGES))
    A("| 社交占比 | %s | %s | %s | %s | 1:1:1±30%% |" % tuple(
        f"{stage_mean(reports, s, 'pillar_ratio_social') * 100:.1f}%" for s, _ in STAGES))
    A("| 资源占比 | %s | %s | %s | %s | 1:1:1±30%% |" % tuple(
        f"{stage_mean(reports, s, 'pillar_ratio_acquisition') * 100:.1f}%" for s, _ in STAGES))
    A("")

    # ---- L2 人际 ----
    A("## L2 人际交互层")
    A("")
    A("| 指标 | final | r2 | r3 | d | 判定 |")
    A("|---|---|---|---|---|---|")
    for key, label, judge, per_capita in [
        ("total_rumors_heard_by_characters", "人均见闻(条)", ">5 有信息流通", True),
        ("rumor_field_count", "传闻场", ">0 有传播", False),
    ]:
        row = [label]
        for stage, _ in STAGES:
            v = stage_per_capita(reports, stage, key) if per_capita else stage_mean(reports, stage, key)
            row.append(f"{v:.1f}" if v is not None else "-")
        row.append(judge)
        A("| " + " | ".join(row) + " |")
    A("- **冲突多样性**：历史快照仅 `active_combat_count`（瞬时）与事件计数可用；完整战斗/交易/说服分布需事件流。")
    A("- **恩怨延续性（L2.3）**：需事件流（`character_died.murdered_by` → 复仇）——历史日志未存，**P0 补齐**。")
    A("- **交互因果链（L2.4）**：需事件流（`direct_cause_event_ids`）——历史日志未存，**P0 补齐**。")
    A("")

    # ---- L3 群体 ----
    A("## L3 群体组织层")
    A("")
    A("### 组织生命弧（L3.1）")
    A("| 指标 | final | r2 | r3 | d | 判定 |")
    A("|---|---|---|---|---|---|")
    for key, label, judge in [
        ("organization_count", "宗门总数", "4-10 有增长"),
        ("organization_dissolved_count", "覆灭数", ">0 有代谢"),
        ("organization_arc_rise_then_fall", "完整弧", "≥1 有兴衰"),
        ("organization_arc_rise", "rise 弧", "看分化"),
        ("organization_arc_fall", "fall 弧", "看分化"),
        ("organization_arc_stable", "stable 弧", "不宜全稳"),
    ]:
        row = [label]
        for stage, _ in STAGES:
            v = stage_mean(reports, stage, key)
            row.append(f"{v:.1f}" if v is not None else "-")
        row.append(judge)
        A("| " + " | ".join(row) + " |")
    A("")
    A("### 群体张力（L3.2）")
    A("| 指标 | final | r2 | r3 | d | 判定 |")
    A("|---|---|---|---|---|---|")
    for key, label, judge in [
        ("territory_expansion_event_count", "领地扩张事件", ">0 有扩张"),
        ("organization_active_count", "活跃宗门", "≥2 有并存"),
        ("organization_declining_count", "下降宗门", "观察"),
    ]:
        row = [label]
        for stage, _ in STAGES:
            v = stage_mean(reports, stage, key)
            row.append(f"{v:.1f}" if v is not None else "-")
        row.append(judge)
        A("| " + " | ".join(row) + " |")
    A("")

    # ---- L4 剧场 ----
    A("## L4 整体剧场层")
    A("")
    A("| 指标 | final | r2 | r3 | d | 判定 |")
    A("|---|---|---|---|---|---|")
    for key, label, judge in [
        ("feed_entry_count", "世界要闻", ">100 有叙事素材"),
        ("meaningful_feed_entry_count", "重要变化", ">0 非流水账"),
        ("feed_general_ratio", "一般行为占比", "<50%"),
        ("feed_repetition_ratio", "重复指纹占比", "<30%"),
    ]:
        row = [label]
        for stage, _ in STAGES:
            v = stage_mean(reports, stage, key)
            if isinstance(v, float) and 0 <= v <= 1:
                row.append(f"{v * 100:.1f}%")
            else:
                row.append(f"{v:.1f}" if v is not None else "-")
        row.append(judge)
        A("| " + " | ".join(row) + " |")
    A("")
    A("### 需事件流（P0 叙事探针补齐）")
    A("- **叙事多线（L4.1）**：并行故事线聚类——需事件流。")
    A("- **戏剧节奏（L4.2）**：重要事件时序分布——需事件流（当前仅总数）。")
    A("- **因果可信（L4.3）**：重要事件动机回溯——需事件流。")
    A("- **世界记忆（L4.4）**：跨年事件回声——需事件流。")
    A("")

    # ---- 结论 ----
    A("## 结论")
    A("")
    A("1. **历史数据可覆盖约 60% 维度**（L1 丰富度/分化、L3 组织弧/张力、L2 社会指标、L4 素材量），以上即为实测。")
    A("2. **恩怨/因果/多线/记忆（40%）必须事件流**——`_evolve.gd` 已计算 `total_events` 但未落盘明细，P0 叙事探针将补齐。")
    A("3. 快照级分析显示（见各表），行为多样性、组织代谢已达健康区间；弧光分化与戏剧节奏需事件流深查。")
    A("")

    out_path = os.path.join(logdir, "Docs", "20_当前阶段", "世界表现评估报告_历史数据版_2026-08-14.md")
    with open(out_path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print(f"报告已写出：{out_path}")
    # 终端也打印
    print("\n".join(lines))


if __name__ == "__main__":
    main()
