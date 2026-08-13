#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""多种子 120 月演进测试对比分析器。
读取 tests/_evolve.gd 落盘的 *_evo_<seed>.log，解析 EVOLVE_* 行，
生成 HTML 对比报告（3 种子 × 8 锚指标 + 1.8/1.9 事件计数 + 失败/警告清单）。
"""
import json
import os
import re
import sys

PROJECT = r"E:\VibeCoding\God's Whisper"
LOGDIR = r"E:\VibeCoding"
SEEDS = ["271828", "135790", "808642"]

# 报告关注的指标键（中文标签）
METRIC_ROWS = [
    ("metrics", "population_count", "人口（锚点 C/E 底座）"),
    ("metrics", "character_count", "人物总数"),
    ("metrics", "single_action_character_count", "单一行为人物"),
    ("metrics", "dominant_action_character_count", "行为高度集中人物"),
    ("metrics", "long_running_job_count", "超长运行 Job 人物"),
    ("metrics", "feed_entry_count", "世界要闻条数"),
    ("metrics", "meaningful_feed_entry_count", "重要变化条数"),
    ("metrics", "feed_general_ratio", "一般行为占比"),
    ("metrics", "feed_repetition_ratio", "重复指纹占比"),
    ("metrics", "organization_count", "宗门总数"),
    ("metrics", "organization_active_count", "活跃宗门"),
    ("metrics", "organization_declining_count", "下降宗门"),
    ("metrics", "organization_dissolved_count", "已覆灭宗门"),
    ("metrics", "organization_arc_collapsed", "兴亡弧·覆灭"),
    ("metrics", "organization_arc_rise_then_fall", "兴亡弧·兴→衰"),
    ("metrics", "organization_arc_rise", "兴亡弧·兴"),
    ("metrics", "organization_arc_fall", "兴亡弧·衰"),
    ("metrics", "organization_arc_stable", "兴亡弧·稳"),
    ("metrics", "pillar_ratio_cultivation", "行为时间·修炼占比"),
    ("metrics", "pillar_ratio_acquisition", "行为时间·资源功法占比"),
    ("metrics", "pillar_ratio_social", "行为时间·社交换信息占比"),
    ("metrics", "movement_time_ratio", "移动时间占比"),
    ("metrics", "destination_utilization_ratio", "人烟密度·目的地瞬占"),
    ("metrics", "destination_coverage_ratio", "人烟密度·目的地时间覆盖"),
    ("metrics", "never_visited_destination_count", "从未踏足目的地数"),
    ("metrics", "active_combat_count", "活动战斗数"),
    ("metrics", "rumor_field_count", "传闻场数"),
    ("metrics", "total_rumors_in_fields", "传闻条数"),
    ("metrics", "resource_negative_count", "资源为负人物数"),
    ("metrics", "long_breakthrough_count", "超长突破人物数"),
    ("metrics", "token_issued_total", "点券发行"),
    ("metrics", "token_redeemed_total", "点券回笼"),
    ("metrics", "token_circulating_total", "点券流通"),
    ("metrics", "move_job_count", "移动 Job 数"),
    ("metrics", "move_job_failed_count", "移动失败数"),
    ("metrics", "in_transit_ratio", "在途占比"),
]


def pct(v):
    try:
        return "%.1f%%" % (float(v) * 100.0)
    except Exception:
        return str(v)


def fmt(key, val):
    if key.endswith("_ratio"):
        return pct(val)
    return str(val)


def parse_log(path):
    if not os.path.exists(path):
        return None
    data = {"seed": None, "months": None, "total_events": None,
            "war_events": None, "join_events": None, "health": None,
            "status": None, "failures": 0, "end_line": None}
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            m = re.match(r"EVOLVE_BEGIN seed=(\d+) months=(\d+) total_events=(\d+)", line)
            if m:
                data["seed"] = m.group(1)
                data["months"] = int(m.group(2))
                data["total_events"] = int(m.group(3))
                continue
            m = re.match(r"EVOLVE_WAR_EVENTS (\d+)", line)
            if m:
                data["war_events"] = int(m.group(1))
                continue
            m = re.match(r"EVOLVE_JOIN_EVENTS (\d+)", line)
            if m:
                data["join_events"] = int(m.group(1))
                continue
            m = re.match(r"EVOLVE_HEALTH_JSON (\{.*\})", line)
            if m:
                try:
                    data["health"] = json.loads(m.group(1))
                except Exception:
                    pass
                continue
            m = re.match(r"EVOLVE_END seed=\d+ months=\d+ failures=(\d+)", line)
            if m:
                data["end_line"] = line
                data["failures"] = int(m.group(1))
                continue
    if data["health"]:
        data["status"] = data["health"].get("status")
    return data


def main():
    rows = []
    for seed in SEEDS:
        p = os.path.join(LOGDIR, "_evo_%s.log" % seed)
        rows.append((seed, parse_log(p)))
    valid = [(s, d) for s, d in rows if d and d["health"]]
    if not valid:
        print("ERROR: no valid evolve logs found")
        sys.exit(2)

    out_parts = []
    out_parts.append("<!DOCTYPE html><html lang='zh-CN'><head><meta charset='utf-8'>")
    out_parts.append("<title>演进测试报告 120月×%d种子</title>" % len(valid))
    out_parts.append("<style>")
    out_parts.append("body{font-family:-apple-system,'Segoe UI',sans-serif;margin:24px;background:#fafafa;color:#222;}")
    out_parts.append("h1{color:#1a3c5e;} h2{color:#274b6d;margin-top:28px;border-bottom:2px solid #cdd;padding-bottom:6px;}")
    out_parts.append("table{border-collapse:collapse;width:100%;background:#fff;margin:10px 0;font-size:13px;}")
    out_parts.append("th,td{border:1px solid #ddd;padding:6px 9px;text-align:right;}")
    out_parts.append("th:first-child,td:first-child{text-align:left;font-weight:600;}")
    out_parts.append("th{background:#eef4f8;position:sticky;top:0;}")
    out_parts.append("tr:nth-child(even){background:#f6f9fb;}")
    out_parts.append(".pass{color:#1a7a3c;font-weight:700;} .warn{color:#b8860b;font-weight:700;} .fail{color:#c0392b;font-weight:700;}")
    out_parts.append(".seedhdr{background:#1a3c5e;color:#fff;}")
    out_parts.append(".note{color:#666;font-size:12px;}")
    out_parts.append("</style></head><body>")
    out_parts.append("<h1>God's Whisper · 演进测试报告（120 月 × %d 种子）</h1>" % len(valid))
    out_parts.append("<p class='note'>生成时间由分析脚本运行时刻；种子：%s。底层崩溃已修复（.godot 全局类缓存核重建），1.8 招人/入宗自愿化、1.9 领地争夺战均接入真实演进。</p>" % ", ".join(s for s, _ in valid))

    # 总览表
    out_parts.append("<h2>一、总览（状态 / 健康 / 1.8·1.9 事件）</h2>")
    out_parts.append("<table><tr><th>种子</th>")
    for s, _ in valid:
        out_parts.append("<th>%s</th>" % s)
    out_parts.append("</tr>")
    overview_rows = [
        ("最终状态", lambda d: "<span class='%s'>%s</span>" % (d["status"], (d["status"] or "?").upper())),
        ("健康失败数", lambda d: d["failures"]),
        ("健康警告数", lambda d: len(d["health"].get("warnings", []))),
        ("总事件数", lambda d: d["total_events"]),
        ("1.9 领地争夺战事件", lambda d: d["war_events"]),
        ("1.8 入宗/招人事件", lambda d: d["join_events"]),
        ("观察月份", lambda d: "%d/%d" % (d["health"].get("observed_months", 0), d["months"])),
        ("state_hash", lambda d: str(d["health"].get("state_hash", ""))[:12] + "…"),
    ]
    for label, fn in overview_rows:
        out_parts.append("<tr><td>%s</td>" % label)
        for s, d in valid:
            out_parts.append("<td>%s</td>" % fn(d))
        out_parts.append("</tr>")
    out_parts.append("</table>")

    # 指标对比表
    out_parts.append("<h2>二、8 锚指标对比</h2>")
    out_parts.append("<table><tr><th>指标</th>")
    for s, _ in valid:
        out_parts.append("<th>%s</th>" % s)
    out_parts.append("</tr>")
    for section, key, label in METRIC_ROWS:
        out_parts.append("<tr><td>%s</td>" % label)
        for s, d in valid:
            val = d["health"].get("metrics", {}).get(key)
            out_parts.append("<td>%s</td>" % (fmt(key, val) if val is not None else "—"))
        out_parts.append("</tr>")
    out_parts.append("</table>")

    # 逐种子失败/警告
    out_parts.append("<h2>三、逐种子 失败 / 警告 明细</h2>")
    for s, d in valid:
        out_parts.append("<h3>种子 %s · 状态 %s</h3>" % (s, d["status"]))
        fails = d["health"].get("failures", [])
        warns = d["health"].get("warnings", [])
        out_parts.append("<p><b>失败（%d）：</b></p><ul>" % len(fails))
        for x in fails:
            out_parts.append("<li class='fail'>%s</li>" % x)
        out_parts.append("</ul>" if fails else "</ul><p class='note'>无</p>")
        out_parts.append("<p><b>警告（%d）：</b></p><ul>" % len(warns))
        for x in warns:
            out_parts.append("<li class='warn'>%s</li>" % x)
        out_parts.append("</ul>" if warns else "</ul><p class='note'>无</p>")

    out_parts.append("</body></html>")
    html = "\n".join(out_parts)
    out_path = os.path.join(PROJECT, "Docs", "20_当前阶段", "演进测试报告_120月x%d种子.html" % len(valid))
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(html)
    print("REPORT_WRITTEN %s" % out_path)
    # 控制台摘要
    for s, d in valid:
        print("seed=%s status=%s failures=%d war=%s join=%s pop=%s orgs=%s active=%s dissolved=%s" % (
            s, d["status"], d["failures"], d["war_events"], d["join_events"],
            d["health"].get("metrics", {}).get("population_count"),
            d["health"].get("metrics", {}).get("organization_count"),
            d["health"].get("metrics", {}).get("organization_active_count"),
            d["health"].get("metrics", {}).get("organization_dissolved_count")))


if __name__ == "__main__":
    main()
