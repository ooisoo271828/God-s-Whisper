#!/usr/bin/env python3
"""m28 存读档等价性（5+5=10）跨进程运行器（2026-08-11 正法化）。

原 test_m28_save_load 在同进程内开 3 个会话（连续10年/前5年/读档后5年），
踩 Godot StringName 全局表 + 静态状态跨会话污染，导致 5+5 恒 ≠ 10 的假失败。
本工具把三段模拟拆到 3 个独立进程（各拥干净全局态，与 run_m1_determinism 同哲学）：

  进程 A  --mode=continuous  连续跑 10 年 → M28_SNAPSHOT(10年终点)
  进程 B1 --mode=save        跑 5 年 → 存档落盘
  进程 B2 --mode=resume      读档 → 再跑 5 年 → M28_SNAPSHOT(10年终点)

判定：A 与 B2 的四元组（state_hash / final_tick / event_count / next_runtime_id）
必须完全一致。PASS 即证明"存档-读档不改变世界演化"（F 锚守恒）。

用法：
    python tools/run_m28_determinism.py [--seed 271828]
"""
import argparse
import subprocess
import sys

PROJECT_DIR = r"E:/VibeCoding/God's Whisper"
GODOT_EXE = r"E:/VibeCoding/Godot_v4.7.1-stable_win64.exe/Godot_v4.7.1-stable_win64_console.exe"
SCRIPT = "res://tests/_run_m28_oneshot.gd"
COMPARE_KEYS = ["state_hash", "final_tick", "event_count", "next_runtime_id"]


def run_mode(mode: str, timeout: int = 600) -> dict | None:
    cmd = [
        GODOT_EXE, "--headless", "--path", PROJECT_DIR,
        "--script", SCRIPT, "--", f"--mode={mode}", "--dump-canonical",
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    if proc.returncode != 0:
        print(f"[mode={mode}] 进程异常退出 code={proc.returncode}", file=sys.stderr)
        print(proc.stdout[-1500:], file=sys.stderr)
        return None
    for line in proc.stdout.splitlines():
        if line.startswith("M28_SNAPSHOT "):
            fields = {}
            for kv in line[len("M28_SNAPSHOT "):].split():
                key, _, value = kv.partition("=")
                fields[key] = value
            return fields
        if line.startswith("M28_ONESHOOT error"):
            print(f"[mode={mode}] {line}", file=sys.stderr)
            return None
        # save 模式不输出快照，只需确认存档成功标记
        if mode == "save" and line.startswith("M28_ONESHOOT mode=save"):
            return {"saved": "1"}
    print(f"[mode={mode}] 未找到 M28_SNAPSHOT（stdout 尾部如下）", file=sys.stderr)
    print(proc.stdout[-2000:], file=sys.stderr)
    return None


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=271828, help="保留参数：种子由 oneshot 常量控制（跨进程一致）")
    args = ap.parse_args()
    _ = args.seed

    print("=== 进程 A：连续 10 年 ===", flush=True)
    a = run_mode("continuous")
    print("=== 进程 B1：5 年 + 存档 ===", flush=True)
    b1 = run_mode("save")
    print("=== 进程 B2：读档 + 5 年 ===", flush=True)
    b2 = run_mode("resume")

    if a is None or b1 is None or b2 is None:
        print("RUN_M28_DETERMINISM: FAILED（存在进程异常）", file=sys.stderr)
        sys.exit(1)

    print("\n=== 10 年终点快照对比 ===")
    print(f"  continuous: {a}")
    print(f"  resume    : {b2}")
    mismatches = [k for k in COMPARE_KEYS if a.get(k) != b2.get(k)]
    if mismatches:
        for k in mismatches:
            print(f"  MISMATCH {k}: continuous={a.get(k)} resume={b2.get(k)}", file=sys.stderr)
        print("RUN_M28_DETERMINISM: FAILED（5+5 != 10，存档系统可能丢失状态）", file=sys.stderr)
    else:
        print(f"RUN_M28_DETERMINISM: PASS（5+5 == 10，四元组全等，F 锚存读档等价成立）")

    # 无论 PASS/FAIL 都做 canonical 结构化 diff，定位哈希分歧的数组（若有）。
    print("\n=== canonical 结构化 diff（定位发散数组）===")
    try:
        subprocess.run(
            [sys.executable, "tools/diff_m28_canonical.py"],
            cwd=PROJECT_DIR, capture_output=False, text=True, timeout=300,
        )
    except Exception as exc:  # noqa: BLE001
        print(f"[diff] 跳过：{exc}", file=sys.stderr)
    sys.exit(1 if mismatches else 0)


if __name__ == "__main__":
    main()
