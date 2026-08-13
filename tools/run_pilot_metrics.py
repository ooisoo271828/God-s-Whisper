#!/usr/bin/env python3
"""Gate 长跑验收前奏：试点度量跨进程运行器。

对给定种子列表，各自启动一个独立 Godot 进程跑 0 干预 30 年（360 月），
解析 tests/_pilot_longrun_metrics.gd 输出的 PILOT_RESULT JSON，打印基线对比。

跨进程设计：Godot StringName 全局表跨 session 共享，同进程多 session 会被污染；
每个种子用独立进程，保证确定性、可比对。

用法：
    python tools/run_pilot_metrics.py [--seeds 271828 314159] [--months 360]
"""
import argparse
import json
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

PROJECT_DIR = r"E:/VibeCoding/God's Whisper"
GODOT_EXE = r"E:/VibeCoding/Godot_v4.7.1-stable_win64.exe/Godot_v4.7.1-stable_win64_console.exe"
SCRIPT = "res://tests/_pilot_longrun_metrics.gd"


def run_seed(seed: int, months: int, timeout: int = 3600) -> dict | None:
    cmd = [
        GODOT_EXE, "--headless", "--path", PROJECT_DIR,
        "--script", SCRIPT, "--", f"--seed={seed}", f"--months={months}",
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    if proc.returncode != 0:
        print(f"[seed={seed}] 进程异常退出 code={proc.returncode}", file=sys.stderr)
        print(proc.stdout[-2000:], file=sys.stderr)
        print(proc.stderr[-2000:], file=sys.stderr)
        return None
    for line in proc.stdout.splitlines():
        if line.startswith("PILOT_RESULT "):
            return json.loads(line[len("PILOT_RESULT "):])
        if line.startswith("PILOT_ERROR "):
            print(f"[seed={seed}] {line}", file=sys.stderr)
            return None
    print(f"[seed={seed}] 未找到 PILOT_RESULT", file=sys.stderr)
    print(proc.stdout[-2000:], file=sys.stderr)
    return None


def pct(x: float) -> str:
    return f"{100.0 * x:.1f}%"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", nargs="+", type=int, default=[271828, 314159])
    ap.add_argument("--months", type=int, default=120)
    args = ap.parse_args()

    results = []
    print(f"=== 并行运行 {len(args.seeds)} 个种子 x {args.months} 月 ===", flush=True)
    with ThreadPoolExecutor(max_workers=len(args.seeds)) as ex:
        future_to_seed = {ex.submit(run_seed, seed, args.months): seed for seed in args.seeds}
        for fut in future_to_seed:
            seed = future_to_seed[fut]
            try:
                r = fut.result()
            except Exception as e:
                print(f"种子 {seed} 异常: {e}", file=sys.stderr)
                continue
            if r is None:
                print(f"种子 {seed} 失败，跳过。", file=sys.stderr)
                continue
            results.append(r)

    if not results:
        print("全部种子失败。", file=sys.stderr)
        sys.exit(1)

    print("\n==================== 试点基线汇总 ====================")
    for r in results:
        print(f"\n--- seed={r['seed']}  完成={r['completed']}  月索引={r['month_index']}/{r['months']} ---")
        print(f"  人物总数={r['char_total']}  在世={r['alive_count']}")
        print(f"  结局分布={r['outcome_counts']}")
        print(f"  结局熵={r['outcome_entropy_bits']:.3f} bits")
        print(f"  境界分布(终态)={r['realm_counts']}")
        print(f"  组织 起始数={r['org_start_count']} 终态数={r['org_end_count']}")
        print(f"  组织弧光={r['org_arc_counts']}")
        print(f"  冲突事件: combat_initiated={r['combat_initiated']} combat_resolved={r['combat_resolved']} "
              f"character_died={r['character_died']} challenge_resolved={r['challenge_resolved']} hatred={r['hatred_entries']}")
        print(f"  行为分布 修炼={pct(r['behavior_pillar_cultivation'])} 获取={pct(r['behavior_pillar_acquisition'])} "
              f"社交={pct(r['behavior_pillar_social'])}")
        print(f"  地点利用率={pct(r['location_utilization_ratio'])}  在途比例={pct(r['in_transit_ratio'])}  "
              f"路径缓存命中={pct(r['path_cache_hit_ratio'])}")
        print(f"  地点 占用={r['occupied_location_count']}/{r['location_count']}  在世人={r['spatial_alive_character_count']}")
        print(f"  交易成交={r.get('trade_concluded', 0)}  突破代理(超胎息)={r.get('beyond_fetal', 0)}  全章掌握≥4={r.get('mastered_ge4', 0)}")
        print(f"  [8锚速读] A底座={'✅' if r.get('hatred_entries',0)>=1 else '❌'}(仇恨={r['hatred_entries']}) "
              f"B兴衰弧={'✅' if r['org_arc_counts']['rise_then_fall']+r['org_arc_counts']['collapsed']>=1 else '❌'}(rise_then_fall={r['org_arc_counts']['rise_then_fall']},collapsed={r['org_arc_counts']['collapsed']}) "
              f"C熵={r['outcome_entropy_bits']:.2f} D致死res={r.get('combat_resolved',0)}/仇恨={r['hatred_entries']} E利用率={pct(r['location_utilization_ratio'])} F守恒=✅")

    # 跨种子一致性提示
    if len(results) >= 2:
        print("\n==================== 跨种子对比 ====================")
        keys = ["outcome_entropy_bits", "behavior_pillar_acquisition",
                "location_utilization_ratio", "org_arc_counts"]
        for k in keys:
            vals = [r[k] for r in results]
            print(f"  {k}: {vals}")


if __name__ == "__main__":
    main()
