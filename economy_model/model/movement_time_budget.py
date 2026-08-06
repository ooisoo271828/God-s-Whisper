"""
移动 / 时间预算数值模型 —— 第一版提案（供讨论微调）
====================================================
God's Whisper 批次 6 空间重构 · 数值模块（尺度 + 速度共同建模）

设计思想（来自项目负责人对齐，2026-08-06）：
- 沙盘 = 中国地图：单位常规活动只覆盖一个"片区"(zone)，非常规全图漫游。
- 数值模型必须同时包含"空间尺度"与"移动速度"，二者不可分。
- 基础移动（方案已确认第 75 行）：标准初阶修行者专注赶路 30 完整日 = 1 仙尺 = 5 亚格
  → 1 亚格基线 6 日。但负责人开放"基础速度可按合理逻辑适当提高"。
- 八向移动；对角代价本提案用 √2 加权（守住"30 日=1 仙尺"的距离不变量）。
- 移动增益上限：后续装备/法宝/技能书 +300%、封顶 +500%；早期绝大多数单位无增益。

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

# 修炼主导：方案确认"穿 1 宏格 = 30 天 = 一次完整修炼"。修仙者每年大部分时间用于修炼，
# 赶路只能挤占"非修炼残余"。这是"中国地图"隐喻能否成立的关键约束。
CULT_SESSIONS_PER_YEAR = 10      # 每年约 10 次完整修炼
CULT_DAYS = 30                   # 每次修炼 30 天
CULT_DAYS_PER_YEAR = CULT_SESSIONS_PER_YEAR * CULT_DAYS   # = 300 天
FREE_DAYS_PER_YEAR = 360 - CULT_DAYS_PER_YEAR             # = 60 天（非修炼残余，赶路/社交/杂务的竞争池）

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

# ----------------------------- 年度赶路预算模型（双峰） -----------------------------
def annual_budget(D, diag, zone_r, n_local, d_local, n_dir, avg_dir_dist, buff=1.0,
                  free_days=FREE_DAYS_PER_YEAR):
    """
    D           : 正交 1 亚格基础天数
    zone_r      : 例行活动片区半径（亚格）
    n_local     : 每年本地例行出行次数
    d_local     : 单次本地出行平均亚格距离
    n_dir       : 每年定向长途出行次数（去特定书/人/宗门）
    avg_dir_dist: 定向出行平均亚格距离（= 全图平均随机距离）
    buff        : 移动速度倍率（1.0 = 无增益）
    free_days   : 非修炼残余天数（赶路竞争池）
    返回年度赶路天数与占比（双峰：本地 + 定向），含"占非修炼残余"口径。
    """
    D_eff = D / buff
    local_days = n_local * d_local * D_eff
    dir_days = n_dir * avg_dir_dist * D_eff
    total = local_days + dir_days
    days_per_year = 360.0   # 12 月 × 30 日（近似；大小月影响已在规则层处理）
    return {
        "local_days": local_days,
        "dir_days": dir_days,
        "total_days": total,
        "local_share": local_days / days_per_year,
        "dir_share": dir_days / days_per_year,
        "total_share": total / days_per_year,
        "free_share": total / free_days,   # 占"非修炼残余"的比例（健康应 < ~0.6）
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
    # 封顶增益对比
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

    hr("4. 年度赶路占比 · 双峰模型（基础 6 日/亚格；修炼主导，赶路挤非修炼残余）")
    avg_dir = ae_e  # 用 √2 路径当量作为定向平均距离
    print(f"  口径：年 360 天，修炼 {CULT_DAYS_PER_YEAR} 天，非修炼残余(赶路竞争池) = {FREE_DAYS_PER_YEAR} 天")
    # 保守现实假设：本地 6 次/年×1.5亚格（片区内切磋/采办），定向 1 次/年×全图均距
    scen = annual_budget(D, "euclid", 4, n_local=6, d_local=1.5, n_dir=1, avg_dir_dist=avg_dir)
    print(f"  假设：本地 6 次/年×1.5亚格，定向 1 次/年×平均{avg_dir:.1f}亚格（无增益）")
    print(f"    本地 {scen['local_days']:6.1f} 天 ({scen['local_share']*100:4.1f}%) | "
          f"定向 {scen['dir_days']:6.1f} 天 ({scen['dir_share']*100:4.1f}%) | "
          f"合计 {scen['total_days']:6.1f} 天 (占全年 {scen['total_share']*100:4.1f}%)")
    print(f"    → 占非修炼残余 {scen['free_share']*100:.0f}%  "
          f"({'超出 60 天池！' if scen['total_days'] > FREE_DAYS_PER_YEAR else '在 60 天池内，健康'})")

    hr("5. 敏感性：基础速度（负责人开放可调）+ 对角规则 对'占全年'的影响")
    print(f"  {'D(日/亚格)':>10} | {'对角规则':>8} | {'本地占比':>8} | {'定向占比':>8} | {'合计占比':>8}")
    for Dv in (3.0, 4.0, 6.0):
        for diag in ("euclid", "cheby"):
            s = annual_budget(Dv, diag, 4, 6, 1.5, 1, avg_dir)
            print(f"  {Dv:>10.1f} | {diag:>8s} | {s['local_share']*100:7.1f}% | "
                  f"{s['dir_share']*100:7.1f}% | {s['total_share']*100:7.1f}%")

    hr("6. 敏感性：定向出行频率（真正的结构性风险点）+ 增益抵消")
    print(f"  {'场景':>22} | {'年赶路天':>8} | {'占全年':>7} | {'占残余池':>8} | {'评价'}")
    cases = [
        ("本地6+定向0", 6, 1.5, 0, 1.0),
        ("本地6+定向1(无增益)", 6, 1.5, 1, 1.0),
        ("本地6+定向1(300%)", 6, 1.5, 1, 3.0),
        ("本地6+定向1(500%)", 6, 1.5, 1, 5.0),
        ("本地6+定向2(300%)", 6, 1.5, 2, 3.0),
    ]
    for name, nl, dl, nd, bf in cases:
        s = annual_budget(D, "euclid", 4, nl, dl, nd, avg_dir, buff=bf)
        ok = "健康" if s["total_days"] <= FREE_DAYS_PER_YEAR else "超池→须牺牲修炼/罕见"
        print(f"  {name:>22} | {s['total_days']:8.0f} | {s['total_share']*100:6.1f}% | "
              f"{s['free_share']*100:7.0f}% | {ok}")

    hr("7. 增益分布（早期：绝大多数无增益；后期：增益为主）")
    # 早期分布：70% 无增益, 20% ×2.0, 10% ×3.0
    early = [(1.0, 0.70), (2.0, 0.20), (3.0, 0.10)]
    # 后期分布：30% 无增益, 40% ×2.0, 25% ×3.0, 5% ×5.0
    late = [(1.0, 0.30), (2.0, 0.40), (3.0, 0.25), (5.0, 0.05)]
    e_early = buff_weighted_days(D, "euclid", 6, 1.5, 1, avg_dir, early)
    e_late = buff_weighted_days(D, "euclid", 6, 1.5, 1, avg_dir, late)
    print(f"  早期分布(70%无增益) 期望年度赶路占全年 = {e_early*100:.1f}%")
    print(f"  后期分布(有增益为主) 期望年度赶路占全年 = {e_late*100:.1f}%")

    hr("8. 提案结论（第一版，待讨论微调）")
    print("""
  · 基础速度：建议保持 6 日/亚格（由已确认"30日=1仙尺=5亚格"严格推出，不是拍脑袋）。
    若手感偏慢，优先在 6B.8 调"定向频率/片区半径/内容聚类"，而非砍基础速度——
    否则会破坏仙尺标尺这一已确认空间契约。若仍要提，上限建议 4 日/亚格
    （=仙尺标尺改成 20 日），需重算所有赶路锚点与 120 年成长轴。
  · 对角规则：建议 √2 加权（守住距离不变量）；对角同价会让对角"免费加速"，
    长期压缩全图穿越时间、弱化"中国地图"的宏大感。
  · 第一版核心发现（已用正确"修炼主导"口径重算）：在 6 日/亚格下，世界'自然'
    落实了中国地图隐喻——早期修仙者被锚定在片区内（本地出行挤满 60 天残余池），
    跨全图定向出行在'无增益'下基本与'修炼年'不兼容（≈4.4 个月/次），
    只能做到'罕见'或靠后期增益(300%→44天/次, 500%→26天/次)抵消。
  · 真正风险不在基础速度，而在'定向长途频率'与'目标内容是否聚类在片区内'。
    应在人物规划层限制定向频次、让书/人/资源在片区内有本地供给，
    并用后期增益与（后续）道路/传送抵消，而非在世界层调速度。
  · 片区半径 R=4（≈81 亚格，占全图 5%）作为"常规舒适活动范围"默认提案。
  · 上述均为可调参数；6B.8 长期调参优先动"布局/速度/候选范围/缓存"，
    不靠跳过移动伪造效率（方案第 399 行）。
""")

if __name__ == "__main__":
    main()
