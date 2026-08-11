#!/usr/bin/env python3
"""对比 continuous 与 resume 的 M28_TRACE_CHAR 轨迹，定位首个分歧月。"""
import re
import sys

DEFAULT_CONT = r"E:/VibeCoding/God's Whisper/trace_cont.txt"
DEFAULT_RES = r"E:/VibeCoding/God's Whisper/trace_res.txt"

LINE_RE = re.compile(
    r"M28_TRACE_CHAR mode=(\w+) month=(\d+) char=(\d+) loc=(\d+) alive=(\w) wage_acq=(-?\d+) info_count=(\d+)"
)


def parse(path):
    out = {}
    with open(path, encoding="utf-8", errors="ignore") as f:
        for line in f:
            m = LINE_RE.search(line)
            if m:
                mode, month, char, loc, alive, wage, info = m.groups()
                out[int(month)] = {
                    "mode": mode, "loc": int(loc), "alive": alive,
                    "wage_acq": int(wage), "info_count": int(info),
                }
    return out


def main():
    cont = parse(sys.argv[1] if len(sys.argv) > 1 else DEFAULT_CONT)
    res = parse(sys.argv[2] if len(sys.argv) > 2 else DEFAULT_RES)
    months = sorted(set(cont) | set(res))
    print("months cont=%d res=%d" % (len(cont), len(res)))
    first_loc = None
    first_wage = None
    for mo in months:
        c = cont.get(mo)
        r = res.get(mo)
        if c is None or r is None:
            print("month %d: missing (%s vs %s)" % (mo, c, r))
            continue
        if c["loc"] != r["loc"] and first_loc is None:
            first_loc = mo
            print(">>> FIRST LOC DIVERGENCE at month %d: cont=%d res=%d" % (mo, c["loc"], r["loc"]))
        if c["wage_acq"] != r["wage_acq"] and first_wage is None:
            first_wage = mo
            print(">>> FIRST WAGE_ACQ DIVERGENCE at month %d: cont=%d res=%d" % (mo, c["wage_acq"], r["wage_acq"]))
    # 打印分歧月附近的窗口
    focus = first_loc if first_loc is not None else first_wage
    if focus is not None:
        print("\n--- window around first divergence (month %s) ---" % focus)
        for mo in range(max(0, focus - 6), min(months[-1] if months else 0, focus + 6) + 1):
            c = cont.get(mo)
            r = res.get(mo)
            cs = "cont loc=%s wage=%s" % (c["loc"], c["wage_acq"]) if c else "cont -"
            rs = "res loc=%s wage=%s" % (r["loc"], r["wage_acq"]) if r else "res -"
            mark = "  <== DIFF" if (c and r and (c["loc"] != r["loc"] or c["wage_acq"] != r["wage_acq"])) else ""
            print("  month %d: %s | %s%s" % (mo, cs, rs, mark))
    else:
        print("NO DIVERGENCE in loc/wage_acq across all months.")


if __name__ == "__main__":
    main()
