"""
移动 / 时间预算数值模型 —— 第一版提案（供讨论微调）
====================================================
God's Whisper 批次 6 空间重构 · 数值模块（尺度 + 速度共同建模）

设计思想（来自项目负责人对齐，2026-08-06）：
- 沙盘 = 中国地图：单位常规活动只覆盖一个"片区"(zone)，非常规全图漫游。
- 数值模型必须同时包含"空间尺度"与"移动速度"，二者不可分。
- 基础移动（方案已确认）：标准初阶修行者专注赶路 30 完整日 = 1 仙尺 = 5 亚格
  → 1 亚格基线 6 日。负责人确认先用着（6 日/亚格 + √2 斜格），仍属可上调的数值模块。
- 八向移动；对角代价用 √2 加权（守住"30 日=1 仙尺"的距离不变量）。
- 移动增益上限：后续装备/法宝/技能书 +300%、封顶 +500%；早期绝大多数单位无增益。

【设计哲学纠偏 · 关键】
- 移动不可单独抽出来当约束：移动本身无意义，它只是"有意义行为"的一个过程。
  单独问"移动时间占全年百分之多少合理"无意义，也无法给出约束答案；
  若基于该约束再去反推其他数值，逻辑链错误——这不是专业游戏设计者的思考方式。
- 本作三大核心"有意义行为类"，时间分配软目标 ≈ 1:1:1（各约 33%）：
    1) 修炼升阶（cultivation）        —— 多静止在基地，几乎无移动；
    2) 出去搞资源/功法书/装备（acquire）—— 需跑到资源点、探索，移动嵌入其中；
    3) 跟其他单位搞关系/交换信息（social）—— 需拜访他人，移动嵌入其中。
- 这是"规划思想要求"，不是要精密凑齐的数值规定：当前设计感判断中，三块比例接近
  1:1:1 即相对合理；后续若发现其他验证原则 / 校验点，再理出新思想比例并调整。
- 对数值模型的实操含义：travel 是类(2)(3) 的子成本，不是第 4 个独立时间桶。
  验算看三块是否大致落入 1:1:1 区域，而非卡"移动占全年百分之多少"。

本脚本不依赖任何 Godot 代码，纯 Python 可独立跑，作为数值提案的"可算草稿"。
运行：python movement_time_budget.py
"""

import math
import random

# ----------------------------- 地图几何（已确认） -----------------------------
GRID = 40                      # 40×40 亚格
N_SUB = GRID * GRID            # 1600 个可寻址亚格
SUB_PER_XIANCHI = 5            # 1 仙尺 = 5 亚格
MACRO = 8                      # 8×8 宏格
DAYS_PER_XIANCHI = 30          # 30 完整日 = 1 仙尺（专注赶路）
BASE_DAYS_PER_SUB = DAYS_PER_XIANCHI / SUB_PER_XIANCHI   # = 6.0 天/亚格（方案基线）

# 行为时间分配：三块软目标 1:1:1（设计哲学，非硬数值规定）
YEAR_DAYS = 360.0              # 12 月 × 30 日（近似；大小月影响在规则层处理）
CATEGORY_DAYS = YEAR_DAYS / 3  # ≈ 120 天：修炼 / 资源装备 / 社交换信息 各一块的软目标
CULT_DAYS_PER_YEAR = CATEGORY_DAYS   # 修炼块 ≈ 120 天（静止，几乎无移动）
# 历史遗留的"非修炼残余池=60天"框架已废弃：移动不是独立桶，不应据此判健康。

# ----------------------------- 成本模型 -----------------------------
def step_cost(dx, dy, D, diag="euclid"):
    """两点间 8 向最短路径耗时（以天计）。D = 正交 1 亚格基础天数。"""
    adx, ady = abs(dx), abs(dy)
    if diag == "cheby":                 # 对角同价：对角"免费加速"
        return D * max(adx, ady)
    # euclid：对角走 √2 距离，花 √2 时间 —— 守住"距离=时间"不变量
    mnx, mny = min(adx, ady), max(adx, ady)
    return D * (mny - mnx) + D * math.sqrt(2) * mnx

def dist_days(p, q, D, diag="euclid"):
    return step_cost(p[0] - q[0], p[1] - q[1], D, diag)

def manhattan(p, q):
    return abs(p[0] - q[0]) + abs(p[1] - q[1])

# ----------------------------- 随机几何统计量 -----------------------------
def avg_manhattan(grid=GRID, samples=20000, seed=12345):
    rnd = random.Random(seed)
    s = 0.0
    for _ in range(samples):
        a = (rnd.randrange(grid), rnd.randrange(grid))
        b = (rnd.randrange(grid), rnd.randrange(grid))
        s += manhattan(a, b)
    return s / samples

def avg_euclid_path(grid=GRID, samples=20000, seed=12345, diag="euclid"):
    rnd = random.Random(seed)
    D = 1.0
    s = 0.0
    for _ in range(samples):
        a = (rnd.randrange(grid), rnd.randrange(grid))
        b = (rnd.randrange(grid), rnd.randrange(grid))
        s += step_cost(a[0] - b[0], a[1] - b[1], D, diag)
    return s / samples   # 以"亚格距离当量"计

# ----------------------------- 成本汇总（仅算账，不作健康判据） -----------------------------
def annual_budget(D, diag, zone_r, n_local, d_local, n_dir, avg_dir_dist, buff=1.0,
                  free_days=60.0):
    """
    仅做"账本"：给定参数算年度移动天数与占比。注意 travel 是子成本，不是独立桶。
    D           : 正交 1 亚格基础天数
    zone_r      : 例行活动片区半径（亚格）
    n_local     : 每年本地例行出行次数
    d_local     : 单次本地出行平均亚格距离
    n_dir       : 每年定向长途出行次数（去特定书/人/宗门）
    avg_dir_dist: 定向出行平均亚格距离（= 全图平均随机距离）
    buff        : 移动速度倍率（1.0 = 无增益）
    free_days   : 仅作参考的历史口径，不再作为健康判据
    """
    D_eff = D / buff
    local_days = n_local * d_local * D_eff
    dir_days = n_dir * avg_dir_dist * D_eff
    total = local_days + dir_days
    return {
        "local_days": local_days,
        "dir_days": dir_days,
        "total_days": total,
        "local_share": local_days / YEAR_DAYS,
        "dir_share": dir_days / YEAR_DAYS,
        "total_share": total / YEAR_DAYS,
        "free_share": total / free_days,   # 仅参考，已非判据
    }

# ----------------------------- 增益分布 -----------------------------
def buff_weighted_days(D, diag, n_local, d_local, n_dir, avg_dir_dist, dist):
    """按增益分布加权，返回年度赶路占比的期望。dist = [(倍率, 占比), ...]"""
    exp = 0.0
    for buff, frac in dist:
        b = annual_budget(D, diag, 0, n_local, d_local, n_dir, avg_dir_dist, buff=buff)
        exp += frac * b["total_share"]
    return exp

# =====================================================================
def hr(t): print("\n" + "=" * 70 + f"\n{t}\n" + "=" * 70)

def main():
    hr("1. 地图几何与全图穿越（基础速度 6 日/亚格）")
    D = BASE_DAYS_PER_SUB
    corner = (0, 0); far = (GRID - 1, GRID - 1)
    for diag in ("euclid", "cheby"):
        full = dist_days(corner, far, D, diag)
        print(f"  对角规则={diag:6s} | 全图对角单向穿越 = {full:6.1f} 天 "
              f"(≈{full/30:.1f} 个月) | 月数为 1 仙尺={DAYS_PER_XIANCHI/D:.2f} 亚格等价")
    print(f"  封顶增益 5.0×(500%) 下全图单向 = {dist_days(corner, far, D/5.0, 'euclid'):.1f} 天")
    print(f"  常见增益 3.0×(300%) 下全图单向 = {dist_days(corner, far, D/3.0, 'euclid'):.1f} 天")

    hr("2. 随机两点平均距离（决定定向出行的单次成本）")
    am = avg_manhattan()
    ae_e = avg_euclid_path(diag="euclid")
    ae_c = avg_euclid_path(diag="cheby")
    print(f"  平均曼哈顿距离        = {am:6.2f} 亚格  → 基础 {am*D:6.1f} 天 ≈ {am*D/30:.1f} 个月/单程")
    print(f"  平均 8 向(√2) 路径    = {ae_e:6.2f} 亚格当量 → 基础 {ae_e*D:6.1f} 天 ≈ {ae_e*D/30:.1f} 个月/单程")
    print(f"  平均 8 向(对角同价)   = {ae_c:6.2f} 亚格当量 → 基础 {ae_c*D:6.1f} 天 ≈ {ae_c*D/30:.1f} 个月/单程")

    hr("3. 片区(zone)例行活动手感（'中国地图'隐喻：本地出行应当便宜）")
    for R in (3, 4, 5):
        cross = step_cost(R, R, D, "euclid")   # 片区对角穿越
        print(f"  zone 半径={R} 亚格 | 片区对角穿越单向 = {cross:5.1f} 天 ≈ {cross/30:.1f} 个月 "
              f"| 片区面积约 { (2*R+1)**2 } 亚格（占全图 {(2*R+1)**2/N_SUB*100:.1f}%）")

    hr("4. 三块行为时间分配（1:1:1 软目标，移动嵌入其中）")
    cat = CATEGORY_DAYS
    avg_dir = ae_e
    print(f"  设计哲学：修炼 : 资源装备 : 社交换信息 ≈ 1:1:1（各 ~{cat:.0f} 天/年，软目标非硬规）。")
    print(f"  移动不是独立桶——它嵌入'资源装备'与'社交换信息'两块（去找资源点/拜访他人）；修炼块基本静止。")
    # 资源装备块 = 本地例行 + 定向远征（含移动）；社交换信息块 = 定向拜访（含移动）
    n_local, d_local = 6, 1.5
    n_dir_res, n_dir_soc = 1, 1   # 每年各 1 次定向（资源远征 + 社交拜访），无增益
    res_block = annual_budget(D, "euclid", 4, n_local, d_local, n_dir_res, avg_dir)["total_days"]
    soc_block = annual_budget(D, "euclid", 4, 0, 0.0, n_dir_soc, avg_dir)["total_days"]
    cult_block = CULT_DAYS_PER_YEAR
    print(f"  假设（无增益）：修炼~{cult_block:.0f}天 | 资源装备块(含移动)~{res_block:.0f}天 "
          f"| 社交换信息块(含移动)~{soc_block:.0f}天")
    print(f"    比例 ≈ {cult_block:.0f}:{res_block:.0f}:{soc_block:.0f}  → 大致接近 1:1:1 即合理，无需精密凑数")
    print(f"    （注：资源/社交块里的移动子成本已含在内；不看'移动单独占全年多少'。）")

    hr("5. 敏感性：基础速度（负责人开放可调）+ 对角规则 对'各块占比'的影响")
    print(f"  {'D(日/亚格)':>10} | {'对角规则':>8} | {'资源块占比':>10} | {'社交块占比':>10}")
    for Dv in (3.0, 4.0, 6.0):
        for diag in ("euclid", "cheby"):
            r = annual_budget(Dv, diag, 4, 6, 1.5, 1, avg_dir)
            s = annual_budget(Dv, diag, 4, 0, 0.0, 1, avg_dir)
            print(f"  {Dv:>10.1f} | {diag:>8s} | {r['total_share']*100:9.1f}% | {s['total_share']*100:9.1f}%")

    hr("6. 敏感性：定向出行频率（结构性风险点）+ 增益抵消 —— 用 1:1:1 区域判断")
    print(f"  {'场景':>22} | {'资源块天':>8} | {'社交块天':>8} | {'修炼:资源:社交':>14} | {'软判据'}")
    cases = [
        ("本地6+定向0", 6, 1.5, 0, 1.0),
        ("本地6+定向1(无增益)", 6, 1.5, 1, 1.0),
        ("本地6+定向1(300%)", 6, 1.5, 1, 3.0),
        ("本地6+定向1(500%)", 6, 1.5, 1, 5.0),
        ("本地6+定向2(300%)", 6, 1.5, 2, 3.0),
    ]
    for name, nl, dl, nd, bf in cases:
        res = annual_budget(D, "euclid", 4, nl, dl, nd, avg_dir, buff=bf)["total_days"]
        soc = annual_budget(D, "euclid", 4, 0, 0.0, 1, avg_dir, buff=bf)["total_days"]
        ratio = f"{CULT_DAYS_PER_YEAR:.0f}:{res:.0f}:{soc:.0f}"
        # 软判断：资源/社交块是否大致接近 120（≈1:1:1 区域），而非卡移动占比
        devs = []
        if res < cat * 0.6 or res > cat * 1.6:
            devs.append("资源块偏" + ("小" if res < cat * 0.6 else "大"))
        if soc < cat * 0.6 or soc > cat * 1.6:
            devs.append("社交块偏" + ("小" if soc < cat * 0.6 else "大"))
        ok = " | ".join(devs) if devs else "近 1:1:1 区域，健康"
        print(f"  {name:>22} | {res:8.0f} | {soc:8.0f} | {ratio:>14} | {ok}")

    hr("7. 增益分布（早期：绝大多数无增益；后期：增益为主）")
    early = [(1.0, 0.70), (2.0, 0.20), (3.0, 0.10)]
    late = [(1.0, 0.30), (2.0, 0.40), (3.0, 0.25), (5.0, 0.05)]
    e_early = buff_weighted_days(D, "euclid", 6, 1.5, 1, avg_dir, early)
    e_late = buff_weighted_days(D, "euclid", 6, 1.5, 1, avg_dir, late)
    print(f"  早期分布(70%无增益) 期望'资源块含移动'占全年 = {e_early*100:.1f}%")
    print(f"  后期分布(有增益为主) 期望'资源块含移动'占全年 = {e_late*100:.1f}%")
    print(f"  （这仍是'子成本占比'，仅供手感；三块整体是否 1:1:1 才是健康判据。）")

    hr("8. 提案结论（第一版，待讨论微调）")
    print("""
  · 基础速度：保持 6 日/亚格（由已确认"30日=1仙尺=5亚格"严格推出）。若手感偏慢，
    优先在世界层调"定向频率/片区半径/内容聚类"，而非砍基础速度——否则破坏仙尺标尺。
    若仍要提，上限建议 4 日/亚格（=仙尺标尺改成 20 日），需重算所有赶路锚点与 120 年成长轴。
  · 对角规则：√2 加权（守住距离不变量）；对角同价会让对角"免费加速"，弱化"中国地图"宏大感。
  · 设计哲学（最关键）：移动本身无意义，只是三类有意义行为的"过程"。三类——修炼升阶 /
    出去搞资源功法装备 / 跟其他单位搞关系交换信息——时间分配软目标 ≈ 1:1:1（各约 33%）。
    这是规划思想，不是要精密凑齐的数值规定；验算看三块是否大致落入 1:1:1 区域即可。
  · 真正可调的旋钮：定向长途频率 与 目标内容是否聚类在片区内。应在人物规划层限制定向频次、
    让书/人/资源在片区内有本地供给，并用后期增益与（后续）道路/传送抵消，而非在世界层调速度。
  · 片区半径 R=4（≈81 亚格，占全图 5%）作为"常规舒适活动范围"默认提案。
  · 上述均为可调参数；6B.8 长期调参优先动"布局/速度/候选范围/缓存"，
    不靠跳过移动伪造效率（方案第 399 行）。
""")

if __name__ == "__main__":
    main()
