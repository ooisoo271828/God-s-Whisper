#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""跨进程确定性回归驱动（2026-08-07 起）。

背景：Godot StringName 全局表跨 session 共享，同进程内先 slow 后 instant 两个 session 时，
第二个会被第一个的字符串状态污染（同 seed 分叉）；独立进程各自干净表、完全确定。
因此 slow/instant 跨速度一致性改为两次独立进程对比，本脚本负责驱动 + 对比。

用法：python tools/run_m1_determinism.py [godot_console_exe]
"""
import os
import re
import subprocess
import sys

GODOT_DEFAULT = r"E:\VibeCoding\Godot_v4.7.1-stable_win64.exe\Godot_v4.7.1-stable_win64_console.exe"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def run_speed(speed: str):
    godot = sys.argv[1] if len(sys.argv) > 1 else GODOT_DEFAULT
    result = subprocess.run(
        [godot, "--headless", "--path", ROOT,
         "--script", "res://tests/_run_m1_oneshot.gd",
         "--", "--speed=%s" % speed],
        capture_output=True, text=True, timeout=900,
    )
    out = result.stdout + result.stderr
    m = re.search(r"M1_LONG_REGRESSION .*?hash=([0-9a-f]+)", out)
    f = re.search(r"M1_ONESHOOT speed=\w+ failures=(\d+)", out)
    return (m.group(1) if m else None, int(f.group(1)) if f else -1, out)


def main() -> int:
    slow_hash, slow_fail, slow_out = run_speed("slow")
    if slow_hash is None:
        print("ERROR: slow 进程未产出 M1_LONG_REGRESSION 行")
        print(slow_out[-2000:])
        return 1
    inst_hash, inst_fail, inst_out = run_speed("instant")
    if inst_hash is None:
        print("ERROR: instant 进程未产出 M1_LONG_REGRESSION 行")
        print(inst_out[-2000:])
        return 1
    ok = (slow_hash == inst_hash) and (slow_fail == 0) and (inst_fail == 0)
    print("M1_DETERMINISM slow=%s failures=%d" % (slow_hash, slow_fail))
    print("M1_DETERMINISM instant=%s failures=%d" % (inst_hash, inst_fail))
    if not ok:
        print("RUN_M1_DETERMINISM: FAILED (hash 不一致或基线断言未过)")
        return 1
    print("RUN_M1_DETERMINISM: PASS (slow==instant==%s)" % slow_hash)
    return 0


if __name__ == "__main__":
    sys.exit(main())
