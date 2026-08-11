#!/usr/bin/env python3
"""对比 continuous/resume 的 M28_TRACE_FIELD（角色所在地点传播场组成），定位首个分歧月。"""
import re
import sys

DEFAULT_CONT = r"E:/VibeCoding/God's Whisper/trace_cont.txt"
DEFAULT_RES = r"E:/VibeCoding/God's Whisper/trace_res.txt"

LINE_RE = re.compile(r"M28_TRACE_FIELD mode=(\w+) month=(\d+) char=(\d+) loc=(\d+) RUMORS=(\d+) (.*)")


def parse(path):
    out = {}
    with open(path, encoding="utf-8", errors="ignore") as f:
        for line in f:
            m = LINE_RE.search(line)
            if m:
                mode, month, char, loc, n, rest = m.groups()
                rumors = rest.strip().split("|") if rest.strip() else []
                out[int(month)] = {"loc": int(loc), "n": int(n), "rumors": rumors}
    return out


def main():
    cont = parse(sys.argv[1] if len(sys.argv) > 1 else DEFAULT_CONT)
    res = parse(sys.argv[2] if len(sys.argv) > 2 else DEFAULT_RES)
    months = sorted(set(cont) & set(res))
    print("months both=%d (cont=%d res=%d)" % (len(months), len(cont), len(res)))
    first = None
    for mo in months:
        c = cont[mo]
        r = res[mo]
        cset, rset = set(c["rumors"]), set(r["rumors"])
        if cset != rset and first is None:
            first = mo
            print("\n>>> FIRST FIELD DIVERGENCE at month %d (loc cont=%d res=%d)" % (mo, c["loc"], r["loc"]))
            print("  only_cont: %s" % sorted(cset - rset))
            print("  only_res : %s" % sorted(rset - cset))
            print("  cont_seq: %s" % c["rumors"])
            print("  res_seq : %s" % r["rumors"])
    if first is None:
        print("NO field divergence in any common month.")
    else:
        # 打印分歧月前后窗口
        print("\n--- window around month %d ---" % first)
        for mo in range(max(0, first - 4), min(months[-1], first + 4) + 1):
            c = cont.get(mo)
            r = res.get(mo)
            cs = set(c["rumors"]) if c else set()
            rs = set(r["rumors"]) if r else set()
            diff = (cs != rs)
            print("  month %d loc=%s/%s n=%s/%s %s" % (
                mo, c["loc"] if c else "?", r["loc"] if r else "?",
                c["n"] if c else "?", r["n"] if r else "?",
                "<== DIFF" if diff else "ok"))


if __name__ == "__main__":
    main()
