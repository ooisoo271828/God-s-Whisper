#!/usr/bin/env python3
"""从 m28 canonical JSON 中抠出 info_items 分歧角色的明细，定位机制。"""
import json
import sys

CONT = r"E:/VibeCoding/God's Whisper/m28_canonical_continuous.json"
RES = r"E:/VibeCoding/God's Whisper/m28_canonical_resume.json"


def load(p):
    with open(p, encoding="utf-8") as f:
        return json.loads(f.read())


def item_sig(it):
    return (it.get("runtime_id"), it.get("kind"), it.get("subject_runtime_id"),
            it.get("topic"), it.get("merge_key"), it.get("value_tier"),
            it.get("acquired_sim_tick"), it.get("expires_sim_tick"),
            it.get("object_runtime_id"), it.get("source_code"))


def main():
    cont = load(CONT)
    res = load(RES)
    ca = cont["characters"]
    ra = res["characters"]
    # 按 runtime_id 对齐角色
    cmap = {c["runtime_id"]: c for c in ca}
    rmap = {c["runtime_id"]: c for c in ra}
    print("characters count: cont=%d res=%d" % (len(ca), len(ra)))
    diverged = []
    for rid in cmap:
        if rid not in rmap:
            continue
        ci = {i["runtime_id"]: i for i in cmap[rid]["decision_state"]["cognition"]["info_items"]}
        ri = {i["runtime_id"]: i for i in rmap[rid]["decision_state"]["cognition"]["info_items"]}
        if set(ci) != set(ri):
            diverged.append(rid)
    print("characters with info_items SET divergence: %s" % diverged)
    for rid in diverged:
        c = cmap[rid]
        ci = c["decision_state"]["cognition"]["info_items"]
        ri = rmap[rid]["decision_state"]["cognition"]["info_items"]
        print("\n==== character runtime_id=%s (cont %d items / res %d items) ====" % (rid, len(ci), len(ri)))
        cset = {i["runtime_id"]: i for i in ci}
        rset = {i["runtime_id"]: i for i in ri}
        only_cont = [i for i in ci if i["runtime_id"] not in rset]
        only_res = [i for i in ri if i["runtime_id"] not in cset]
        print("-- ONLY in continuous (%d) --" % len(only_cont))
        for i in sorted(only_cont, key=lambda x: x["runtime_id"]):
            print("   ", item_sig(i))
        print("-- ONLY in resume (%d) --" % len(only_res))
        for i in sorted(only_res, key=lambda x: x["runtime_id"]):
            print("   ", item_sig(i))
        # 共有但字段不同
        common = [i["runtime_id"] for i in ci if i["runtime_id"] in rset]
        diff_fields = []
        for k in common:
            if item_sig(cset[k]) != item_sig(rset[k]):
                diff_fields.append(k)
        if diff_fields:
            print("-- COMMON but field-differ (%d): %s --" % (len(diff_fields), diff_fields))
            for k in diff_fields:
                print("   cont:", item_sig(cset[k]))
                print("   res :", item_sig(rset[k]))


if __name__ == "__main__":
    main()
