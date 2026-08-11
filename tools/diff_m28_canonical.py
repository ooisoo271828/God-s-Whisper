#!/usr/bin/env python3
"""m28 canonical 世界态结构化 diff（2026-08-11 定位哈希分歧用）。

连续(coninuous) 与 读档续跑(resume) 各落一份 canonical JSON（由 tests/_run_m28_oneshot.gd --dump-canonical 产出）。
本脚本做递归结构化比较：
  - 字典：键集合 + 逐键递归（字典键已规范化排序，顺序无关）
  - 数组：
      * 长度比较
      * 集合比较：按元素稳定 id（runtime_id/event_id/command_id/...）判定"内容是否一致"
      * 顺序比较：逐元素 id 对齐，报告首个错位索引（定位"内存序 vs 读档序"分歧）
  - 标量：直接比较

输出：发散路径（限量）+ 叶子字段名频次表（频次最高的数组字段即罪魁）。
用法：
    python tools/diff_m28_canonical.py [cont.json] [res.json]
默认路径：E:/VibeCoding/God's Whisper/m28_canonical_continuous.json 与 m28_canonical_resume.json
"""
import json
import sys
from collections import Counter

DEFAULT_CONT = r"E:/VibeCoding/God's Whisper/m28_canonical_continuous.json"
DEFAULT_RES = r"E:/VibeCoding/God's Whisper/m28_canonical_resume.json"

ID_KEYS = [
    "runtime_id", "event_id", "id", "command_id", "location_runtime_id",
    "actor_id", "target_id", "item_id", "slot_runtime_id", "appointment_runtime_id",
    "report_runtime_id", "issue_runtime_id", "decision_runtime_id", "reservation_runtime_id",
    "task_runtime_id", "trace_runtime_id", "organization_runtime_id", "character_runtime_id",
]


def load(path: str):
    with open(path, encoding="utf-8") as f:
        return json.loads(f.read())


def derive_id(x):
    if isinstance(x, dict):
        for k in ID_KEYS:
            if k in x:
                return (k, x[k])
    return None


def diff(a, b, path: str, out: list):
    if isinstance(a, dict) and isinstance(b, dict):
        ka, kb = set(a.keys()), set(b.keys())
        if ka != kb:
            out.append((path, "DICT_KEYS differ only_a=%s only_b=%s" % (sorted(ka - kb), sorted(kb - ka))))
        for k in (ka & kb):
            diff(a[k], b[k], "%s.%s" % (path, k), out)
    elif isinstance(a, list) and isinstance(b, list):
        if len(a) != len(b):
            out.append((path, "LIST_LEN %d != %d" % (len(a), len(b))))
        ids_a = [derive_id(x) for x in a]
        ids_b = [derive_id(x) for x in b]
        set_a, set_b = set(ids_a), set(ids_b)
        if set_a != set_b:
            out.append((path, "SET differs only_a=%s only_b=%s" % (sorted(set_a - set_b), sorted(set_b - set_a))))
        # 顺序比较：首个错位索引
        for i in range(min(len(a), len(b))):
            if ids_a[i] != ids_b[i]:
                out.append((path, "ORDER differs at idx %d: a=%s b=%s" % (i, ids_a[i], ids_b[i])))
                break
        else:
            # 同序 -> 递归比较内容
            for i in range(min(len(a), len(b))):
                diff(a[i], b[i], "%s[%d]" % (path, i), out)
    else:
        if a != b:
            av, bv = (repr(a)[:80], repr(b)[:80])
            out.append((path, "VALUE %s != %s" % (av, bv)))


def main():
    cont_path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_CONT
    res_path = sys.argv[2] if len(sys.argv) > 2 else DEFAULT_RES
    cont = load(cont_path)
    res = load(res_path)
    out = []
    diff(cont, res, "root", out)

    # 叶子字段名频次（path 最后一个 '.' 之后的片段）
    tally = Counter()
    for p, _msg in out:
        seg = p.split(".")
        leaf = seg[-1] if seg else p
        tally[leaf] += 1

    print("=== m28 canonical diff: %s  vs  %s ===" % (cont_path, res_path))
    print("TOTAL DIVERGENCES: %d" % len(out))
    print("--- first 60 divergence paths ---")
    for p, msg in out[:60]:
        print("  %s :: %s" % (p, msg))
    print("--- TALLY by leaf field (top 30) ---")
    for k, v in tally.most_common(30):
        print("  %s: %d" % (k, v))


if __name__ == "__main__":
    main()
