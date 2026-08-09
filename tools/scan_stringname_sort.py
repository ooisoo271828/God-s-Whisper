#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""StringName 排序巡检器（2026-08-09 建立）

【背景】
Godot 的 `StringName::operator<` 实现为 `return _data < p_name._data;`，
比较的是内部驻留指针地址而非字典序。因此对 `Array[StringName]` 调用默认的
`Array.sort()`，得到的顺序取决于这些 StringName 在**本进程**中被首次驻留的先后，
与内容无关。

真实后果：
  * 同进程内先跑过其它世界 → 全局 StringName 表被污染 → 后续世界排序结果改变；
  * 读档时才从字符串重新驻留的 id，指针序与连续跑不同 →
    「存档读档再跑」与「连续跑」产生真实行为分歧（技能抽取、保留槽位…），
    不只是 canonical 哈希漂移。

【用法】
    python tools/scan_stringname_sort.py          # 巡检，发现违规返回码 1
修复方式：改用 `DeterministicSort.string_names_in_place(...)`
（见 src/sim/ordering/deterministic_sort.gd）。
"""

import io
import os
import re
import sys

ROOTS = ["src", "tests", "tools"]
SORT_PAT = re.compile(r'(?:^|[^\w.])([A-Za-z_][\w.]*)\.sort\(\)')
PARAM_PAT = re.compile(r'([A-Za-z_]\w*)\s*:\s*Array\[StringName\]')
PROP_PAT = re.compile(r'^var\s+([A-Za-z_]\w*)\s*:\s*Array\[StringName\]', re.M)


def gd_files():
    for root in ROOTS:
        if not os.path.isdir(root):
            continue
        for dirpath, _dirs, names in os.walk(root):
            for name in names:
                if name.endswith(".gd"):
                    yield os.path.join(dirpath, name).replace("\\", "/")


def main():
    files = sorted(gd_files())

    # 全仓声明为 Array[StringName] 的成员名（跨文件属性访问也要覆盖）
    sn_props = {}
    sources = {}
    for path in files:
        src = io.open(path, encoding="utf-8").read()
        sources[path] = src
        for m in PROP_PAT.finditer(src):
            sn_props.setdefault(m.group(1), set()).add(path)

    violations = []
    for path in files:
        src = sources[path]
        local_sn = set(m.group(1) for m in PARAM_PAT.finditer(src))
        for lineno, line in enumerate(src.split("\n"), 1):
            for m in SORT_PAT.finditer(line):
                base = m.group(1).split(".")[-1]
                if base in local_sn:
                    why = "局部/形参声明为 Array[StringName]"
                elif base in sn_props:
                    why = "成员 Array[StringName]，声明于 " + ", ".join(sorted(sn_props[base]))
                else:
                    continue
                violations.append((path, lineno, line.strip(), why))

    if not violations:
        print("[OK] 未发现对 Array[StringName] 的默认排序。")
        return 0

    print("[FAIL] 发现 %d 处对 Array[StringName] 的默认 .sort()（按指针地址排序，非确定性）：\n" % len(violations))
    for path, lineno, line, why in violations:
        print("  %s:%d" % (path, lineno))
        print("      %s" % line)
        print("      原因：%s" % why)
    print("\n修复：改用 DeterministicSort.string_names_in_place(...) —— src/sim/ordering/deterministic_sort.gd")
    return 1


if __name__ == "__main__":
    sys.exit(main())
