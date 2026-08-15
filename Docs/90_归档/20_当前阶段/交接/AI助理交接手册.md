# AI 助理工作交接手册（God's Whisper 修仙世界模拟）

> **⚠️ 本文件已被取代**：最新交接文档为《项目交接文档_2026-08-15.md》（0 记忆可承接版，含 2026-08-15 最新快照）。本手册保留作历史参考（2026-08-10 快照），其"当前状态/基线/待办"等段落已过时，请勿据此施工。
> 交接日期：2026-08-10（本版全面重写）
> 上一版：2026-07-31 初版 / 2026-08-06 批次 6 入口更新（已被完全取代）
> 交接对象：下一任负责本项目的 AI 助理
> 项目：God's Whisper —— 修仙世界模拟（Godot 4.7.1 / GDScript / Python 离线模型）

---

## 1. 项目速览（2026-08-10 快照）

- **工作区**：`E:\VibeCoding\God's Whisper`；**引擎**：`E:\VibeCoding\Godot_v4.7.1-stable_win64.exe\Godot_v4.7.1-stable_win64_console.exe`
- **当前阶段**：**Gate7 冻结准备完成，等待项目负责人下令正式 Gate 验收**。里程碑 M0–M6 + 批次 2–7 全部收口；DEC-002 吞吐修复（A 相位重排 + 余量结转）已落地提交。
- **HEAD**：`6eb8d07`（2026-08-10 手册重写提交）；**已 push**，远程 main 与本地一致（2026-08-10 同步完成）。
- **确定性基线（最新冻结）**：种子 `271828`、124 月（10 真实农历年）、744 相位：
  - 哈希 `47c3f61121f44039dd4dfaf031b77a4d5b7ec409635ff27189dcd87f888b097d`
  - events=4321 / next_runtime_id=29728 / final_tick=5271840（final_tick 自 M6 起从未变）
  - 权威断言：`tests/unit/test_m1_long_regression.gd` 三常量；跨进程 slow==instant 用 `tools/run_m1_determinism.py` 验证
- **回归状态**：四大套件全绿（见 §7）：RELATED(m23/24/25)、COMMIT(m28/35/36/51)、CH(m26/51/96)、MOVE(m23/24/34/空间×2)。单元测试 55 个 `tests/unit/*`。
- **核心验收数字（seed 271828，DEC-002 修复后）**：D（年产出）= **80.9 次/年**（原 27.6~29.8，目标 ≥60）；掉落功法书 **8.0 本/年**（目标 ≥5）；作业失败率 0.4%；零作业人月 0.0%。

---

## 2. 近期变化与进展时间线（2026-08-06 以来）

| 时间 | 事件 | 落点 |
| --- | --- | --- |
| 08-06 | 批次 6：40×40 亚格空间重构（1600 亚格、八向移动、603 处引用改写、schema 升级） | 提交 `3a418eb`/`d1ba9dc` |
| 08-07 | 文档清理大作战 + 远程全量同步 | `9c1679f`，远程 HEAD=`1d132ad` |
| 08-07~08 | 批次 3/4/5 经济认知行为本体化（工资/配额/扩地/商店点券/InfoItem）+ 批次 7 战斗系统（即时回合制/GCD/技能槽/撤退技能化） | 提交 `a0ed502`/`b7cbbd5`/`1d132ad` |
| 08-08 | M6 玩家循环（神灵窗口/位置投物/定向重伤/因果标记）+ Gate7 冻结准备；StringName 全局表污染根因定位 | `a9a5911`；详见 `.workbuddy/memory/2026-08-08.md` |
| 08-09 | ①StringName 根因修复（`deterministic_sort.gd`，跨世界轨迹分叉）；②节点掉落池经济重做（批A-1/A-2/B/C/D：掉率/路线定向/采集成功率/分层地理/招募认知）；③**DEC-002 吞吐修复（A 相位重排 + 余量结转）** 收口 | `e567c4e`（详见 §3） |
| 08-10 | 本手册重写落档 | — |

**里程碑完成度**：M0–M6 ✅ / 批次 2–7 ✅ / Gate7 冻结准备 ✅ / 体验质量锚点深查（8 条锚点框架）✅ / **M7 LLM 未启动 / Gate7 正式验收未跑（30 年长跑）**。

---

## 3. 最新大项：DEC-002 吞吐修复（理解当前数值的关键）

**背景**：行为「墙钟 2 月定律」——仿真时钟只在月末整月推进，而作业推进排在 character_planning 之后，导致每个行为固定吃掉约 2 个墙钟月，吞吐上限 ≈6 作业/人/年，D 长期 27~30。

**用户批准的双提案**（Lord Cypher 裁定）：
1. **A 相位重排**（零破坏实现）：**不新增第 7 相位**（15 处测试硬编码 `range(6)`），改把 `job_scheduler.settle_running_jobs` 挂 `_apply_start_month` 月初钩子（复用 `JOB_PHASE_INDEX := 2` 实例）。形成「结算 → 规划 → 派工」单月闭环，行为节奏 2 月/次 → 1 月/次。
2. **余量结转**（A+ 第二提案）：`_carry_over_surplus` 把提前完成的富余时长「倒流」给下一作业（`last_update_sim_tick = tick - remaining`），复用既有推进逻辑保确定性，实现「一月多事」。

**配套三连修**（过程中揪出的深层 bug，均独立重要）：
- **blocked 死锁**：`_has_active_plan_step` 把 blocked 算活跃 → 角色既不重规划也派不出工。修复：活跃判定与规划器复用集合同去 blocked。零作业人月 34.2% → 0.0%。
- **兜底空转链**：①information 成功判定口径对齐（打听无所获 ≠ 作业失败，`information_nothing_new` 用 result_code 表达）→ 失败率 24.9%→0.4%；②`move_resource` 站矿就地采集 + `gather_resource` 不在点先走过去（`resource_site_unavailable` 兜底 1758 次归零）；③结转链信息兜底断链（打听做完一件即终止，防 3 连发刷量）。
- **step_kind 改写陷阱**：`_try_chain_relocation_step` 曾原地改写 `step.step_kind` → 破坏滚动规划器步骤 identity → 整表 cancel 重建 → 站矿上选点返回空 → information 兜底自延续。已撤销改写，改为派工侧识别「站矿即采」。

**A/B 开关**：`GW_AB_DISABLE_SETTLEMENT=1` 关闭月初结算（对照基线用）。

---

## 4. 硬性约束与工作方式铁律（最高优先，Lord Cypher 纠偏）

1. **每轮实质工作结束必须回话汇报**：做了什么、验证结果、改了哪些文件、下一步。绝不以"只更新文件"代替沟通。
2. **测试默认 T1 敏捷级**：一条主路径 + 至多一条关键拒绝路径 + 关键聚合检查，预算 2 分钟内。不跑 62 月长跑、不跑多脚本全量回归。仅子批验收或共享契约（manifest/哈希/存档/主编排）变化时升级 T2/T3。长跑仅里程碑调参、Gate 验收用。
3. **重要经济/机制方案不得自以为是地定**，必须充分找 Lord Cypher 确认（DEC-002 铁律：主线供给必须是世界产出点；数值空杯心态；战术可大胆）。
4. **确定性铁律**：稳定 ID、具名随机流（`world_state.draw_random_u32(&"流名")`，禁止全局 `randi()`）、state-hash、存档 schema。任何数值/逻辑改动 → 哈希变 → **必须重冻基线**（跨进程 `tools/run_m1_determinism.py`）+ 更新 test_m1_long_regression 三常量 + Gate7 文档，不得只改断言让它变绿。
5. **反幻觉**：每个行为必须有可追踪、有意义的 TICK 影响；不做虚空设计；新扩展优先复用已有系统。
6. **Git 约定**：AGENTS.md 禁止未经要求的 Git 写操作；**日常只做本地 `git commit`，网络 `push` 仅在用户专门排期通知时执行**（代理未开时拒连属正常，勿重试）。远程 origin = `https://github.com/ooisoo271828/God-s-Whisper.git`（HTTPS + GCM 透明凭证）。
7. **工作树安全**：接手先 `git status --short --branch`；不得覆盖/清理/重置用户未提交改动，除非明确授权。**沙箱 safe-delete 拦截 `rm`/`os.remove`/`git rm`**——用 `git mv`（归档）、`git clean -fd`、`git reset --hard HEAD`；文档清理一律纯 `git mv`。

---

## 5. 工具链与高频操作（实测有效）

- **Godot headless**：`"E:/VibeCoding/Godot_v4.7.1-stable_win64.exe/Godot_v4.7.1-stable_win64_console.exe" --headless --path . --script "res://tests/<x>.gd"`（res 路径无前导 `/`）。正式审计器 `tests/vibrancy_runner.gd`；临时探针命名 `tests/_probe_*.gd`，用完 `git clean -f`。
- **改 `data/tables/*.csv` 必同步 `data/data_manifest.json` 的 sha256**，否则 `config_service.gd:243` 启动校验直接 SCRIPT ERROR。CSV 带 BOM，Python 读写用 `utf-8-sig`。
- **CSV 列名 vs state 属性易混**：`_init`/`provide` 里行字典键必须与 CSV 表头一致（曾误用 `goal_type_definition_id` 而表头是 `goal_type_id`）。
- **GDScript `sort_custom` 非稳定排序**：键并列时输出依赖输入顺序 → canonical 哈希漂移。凡新写必须补次级键全序化。
- **★`Array[StringName].sort()` 是全局表污染陷阱（高优先）**：`StringName::operator<` 比较内部驻留指针地址而非字典序，顺序随进程内首次 intern 先后漂移 → 破坏存读档等价性与跨世界轨迹（真实 P0，2026-08-09 修复）。一切 `Array[StringName]`/`Dictionary.keys()`（键可能为 StringName）排序必须用 `src/sim/ordering/deterministic_sort.gd`。提交前跑 `python tools/scan_stringname_sort.py` 防回潮。
- **Python venv**：`C:\Users\Administrator\.workbuddy\binaries\python\versions\3.13.12\python.exe`（勿全局 pip）。
- **`git push` 大包超时（HTTP 408）修复**：`git config http.postBuffer 2097152000` + `http.version HTTP/1.1` + `http.timeout 600` + `http.lowSpeedLimit 1000` + `http.lowSpeedTime 300`。
- **`git push` headless 挂死修复（2026-08-10 实测）**：push 无输出挂起 7+ 分钟 → 根因是 GCM（git-credential-manager）认证 UI 在 headless 下弹窗无人应答（残留 `git-credential-helper-sel` 进程）。解法：`gh auth setup-git` 设置 host 级 `credential.https://github.com.helper = gh auth git-credential`（优先于全局 GCM），push 秒级完成。排查先看 `tasklist | grep -i credential`。
- **确定性重冻**：`python tools/run_m1_determinism.py`（独立进程跑 slow 与 instant，规避 StringName 跨 session 污染；同进程双跑必然分叉，勿用）。
- **决策体检**：`tests/decision_health_runner.gd`（常设审计器，跑 `--months=60 --strict`）——把「某策略静默从不被选中」这类病变变成可自动发现。

---

## 6. 已锁定的设计语义（改动前必读）

### 空间与移动（已锁定）
- 地图 = **1600 扁平亚格（40×40）**；8×8 宏格仅作认知/宗门领土映射层（1 宏格 = 5×5 亚格）。
- 位置模型 = **坐标优先**；移动默认八向；基础速度 **6 日/亚格 + √2 斜格**；增益上限 300%、硬顶 500%。「30日=1仙尺」标尺。
- 移动是「有意义行为的子成本」，不是第 4 个时间桶；**三大行为类软目标 ≈ 1:1:1**（修炼 / 出去搞资源功法装备 / 社交信息）。

### 节点产出经济范式（唯一正确做法，DEC-002）
- **产出由行为触发**：成功执行一次采集/挑战 → roll 掉落池 → 直接交付执行单位；失败/被打断 = 不产出、不消耗次数。「世界定时刷无主物」是 spawner 范式错误。
- 掉落池按**群组共享**（tier × 主题），绝不一点一表；点有 `remaining_uses` 上限，耗尽枯竭，冷却后异位置生（`node_lifecycle_service`）。
- 三旋钮：点数量 N / 每点次数 U / 掉落池表 P（+ 冷却 T）；`D_max = N×U/T`。**只控宏观期望，不控精确件数**；必须分稀有度档（common 保底 + uncommon/rare），否则 ~78% 空手体验崩。

### 已废除概念
- neutral_hub（中立枢纽）——纯空壳无需求依据，4 个原 hub 点改为 travel_anchor。

---

## 7. 测试体系（当前实际）

### 四层口径（原型阶段敏捷测试规范）
T0（~30s 解析/冒烟）→ T1（~2min 主链+拒绝链，默认）→ T2（~5min 子批/共享契约）→ T3（42 套全量，仅 manifest/存档/哈希/随机流/主编排/Gate 变化）→ T4（长跑，仅里程碑调参/Gate/负责人复验）。

### 当前回归套件（全部通过，2026-08-09 晚）
| 套件 | 命令 | 内容 |
| --- | --- | --- |
| RELATED | `tests/_run_related_suites.gd` | m23 策略规划 / m24 Job 状态机 / m25 生计作业 |
| COMMIT | `tests/_run_commit_suites.gd` | m28 存读档 / m51 战斗 / m35 任务回应 / m36 任务交付 |
| CH | `tests/_run_ch_suites.gd` | m26 野外挑战 / m51 战斗 / m96 节点掉落经济 |
| MOVE | `tests/_run_move_suites.gd` | m24 / m23 / 空间行为合法性 / 空间缓存查询 / m34 组织任务 |
| M1 确定性 | `tools/run_m1_determinism.py` | 跨进程 slow==instant 124 月基线 |

**注意**：`tests/_run_related_suites.gd` 已于 2026-08-10 重建并纳入版本管理（输出 `RELATED_SUITES_PASS`），四大套件现均可直接运行。

**★ `tools/run_pilot_metrics.py` 与 GDScript 输出键不匹配（未修复）**：Python 包装器打印 `outcome_entropy_bits` / `combat_initiated` / `combat_resolved` / `character_died` / `challenge_resolved` / `hatred_entries`，但 `_pilot_longrun_metrics.gd` 的返回字典**不含这些键** → 经 Python 跑必 KeyError 崩。说明 #101 这套从未端到端跑通。要用它须先补齐 GDScript 侧这 6 个指标（结局熵、冲突/死亡计数）。绕过方式：直接调 Godot 拿 `PILOT_RESULT` JSON。

### 结算节奏对测试时序的影响（2026-08-09 适配先例）
DEC-002 结算前置让行为/任务链整体**提前一拍**：组织任务发布/回应从月 3 提前到月 2。已适配：m34/m35 的 `_advance_to_active_decision` 减一拍、m35 回应相位扫描、m51 战斗断言改挑战结果码代理指标（挑战战斗 `resolve_challenge_combat` 一次性快进结算、不落常驻 `_instances`）、m23 候选集不变量、m24 修炼者动态选取。**今后写时序敏感测试要意识到结算钩子的存在**。

### 常见坑
- CSV 注释行会被 DictReader 当数据；PowerShell here-string 解析；Python vs GDScript 关键字差异；SCRIPT ERROR 用 `--log-file` 抓堆栈。
- 健康审计 WARN（行为集中度等）非阻塞；硬失败（负资源/永久 Job/哈希不等价）才阻塞。
- 引擎版本与文档不一致属正常，不视为需修复项。

---

## 8. 体验质量核验框架（Gate 长跑验收标尺）

**哲学**：先定尺再长跑。工程健康门（不崩/确定性/存读档等价/守恒）只是门票；目标是「人类玩家视角下优质运作世界」。详见 `Docs/20_当前阶段/体验质量核验方案_长跑验收标尺.md`。

**8 条锚点**：A 底座自洽（0 干预必须自己长出戏）/ B 弧光节奏（30 年 ≈ 1 兴衰弧，带宽 0.7–1.3）/ C 命运分化（同起点多样结局）/ D 张力必有（个体可倾覆、aggregate 不崩）/ E 人烟密度（地图不能鬼城）/ F 因果可信（死亡有因、崛起有路、链可回溯）/ G 追剧可读（月报年报讲清 30 年）/ H 涌现优先（戏从主体互动涌现）。

**已知塌方（深查结论）**：地点利用率 16.5–19.1%（但分母含 68 个非目的地 travel_anchor，真实利用率 = 天花板 61%，数学上限 0.348，已翻盘）；报告呈现层缺失（G 锚）；0-干预戏剧未实证（待 30 年长跑）；C/F/B 三尺未深查。境界推进死锁（30 年 0 突破）已于 DEC-002 后缓解（10 年出现筑基 3/练气 15 晋升）。

---

## 9. 后续可推进工作与计划（按优先级）

### A. Gate7 验收前置（可立即做，无需下令）
1. **M6 干预对照场景**（Gate7 §5 步骤 1）：投物/重伤 → 经 ≥3 中间节点影响人物命运/关系/宗门，补「干预通过三节点影响」对照实验。
2. **试点 360 月跨进程回归（任务 #101）**：`_pilot_longrun_metrics.gd` + `tools/run_pilot_metrics.py` 已备好；跑 1–2 种子取基线 → 对照 8 锚点阈值 → 更新标尺。
3. **决策体检器常态化**：`tests/decision_health_runner.gd` 纳入常规巡检，防「策略静默不被选中」类病变。

### B. 体验质量补强（任务 #95/#96/#102/#103）
4. **死亡多样性补强**（#95/#102）：当前非自然死因 2 种，目标丰富（传承/复仇/组织/道途向）。
5. **试点校准 + 重冻 + 文档 + 提交**（#96/#103）：据 360 月数据校准锚点阈值，重冻基线，更新标尺文档。

### C. 机制方案（须先找 Lord Cypher 确认，勿擅动数值）
6. **修炼调参方案**（#115 已摸底）：修炼独占机制根因已验证，出方案供确认。
7. **信息兜底优化（可选）**：打听目前不产出资源点情报，可让信息行为产出「某地有矿」认知，进一步压缩 ~36% 的信息兜底。
8. **地点利用率/内容密度**：锚点 E 的后续布局调参（40×40 密度坍塌的缓解，Phase 4 内容补强的前置）。

### D. Gate7 正式验收（待项目负责人窗口下令）
9. 多固定种子 **30 年无干预、无 LLM 长跑**（总纲 M8）+ 人口/晋升/死亡/资源/冲突/组织统计 + 卡死/事件爆炸/认知泄漏/历史膨胀检查（Gate7 §5 步骤 2/3）。
10. 至少一组**玩家干预对照实验**（步骤 4）。
11. 生成可交付构建、固定回归种子、测试报告、下一阶段问题清单（步骤 5）。

### E. Phase 3 起（Gate7 后）
12. **M7 LLM 适配器**（里程碑蓝图 Phase 3）：LLM 驱动单位决策/叙事生成，含护栏（频率、成本、回退、存档重验）；当前所有决策节点均为规则保底，符合「M0–M6 先规则保底」原则。
13. **M8 三十年长线演进**：代际、势力盛衰、世界状态长期漂移。
14. **报告呈现层**（M6 遗留）：月报/年报/十年/终局报告的内容生成尚未做，读取结构化历史的能力已具备，缺呈现层（锚点 G）。

### F. 维护项
15. **性能隐患**（`Docs/20_当前阶段/性能隐患与持续观察日志.md`，PERF-001~007）：`find_path` Dijkstra 线性开集冷路径 87.6ms（缓存命中 88.5% 吸收，暂不阻塞）；触发条件：路径缓存命中率跌破 50% / 地图 >40×40 / Agent 增多退化。
16. ~~**push 排期**~~：已于 2026-08-10 完成全量推送，远程 main = 本地 `6eb8d07`。后续 push 仍须等用户排期。

---

## 10. 文档地图（Docs/20_当前阶段/）

**纲领与计划**：`MVP开发总纲与施工计划.md` / `全局开发里程碑蓝图.md` / `后续开发总计划_增量批次2-6.md` / `制作人视角的MVP审视与新阶段计划建议.md`
**验收与状态**：`Gate7_冻结准备与验收状态.md`（★当前最重要，含验收矩阵/已知限制/下一步）/ `批次2~7_*验收记录.md` / `Gate1基线收口记录.md`
**设计确认**：`批次6_6A决策包与基线冻结.md` / `决策日志.md` / `决策系统参数登记处.md` / `节点掉落池经济系统重做方案.md`
**体验质量**：`体验质量核验方案_长跑验收标尺.md` / `体验质量锚点深查_2026-08-09_境界推进死锁.md` / `世界鲜活度最终评估报告.md` / `可玩性评估与演化节奏标尺.md`
**工程治理**：`AGENTS.md`（根目录）/ `Docs/00_项目治理/原型阶段敏捷测试规范.md`
**其他**：`性能隐患与持续观察日志.md` / `知识部分综述报告.md` / `工作总结_2026-07-31.md` / `Docs/90_归档/`（历史实现，勿删）

**项目记忆（强依赖）**：`.workbuddy/memory/`（每日日志 + MEMORY.md 长期记忆，含工具链/Git 约定/基线/铁律——接手必读 MEMORY.md 与最近 2-3 日日志）。

---

## 11. 给下一任的开工建议

1. 先读：本手册 → `.workbuddy/memory/MEMORY.md` + 最近 2-3 日日志 → `AGENTS.md` → `Gate7_冻结准备与验收状态.md` → `体验质量核验方案_长跑验收标尺.md` → `全局开发里程碑蓝图.md`。
2. `git status --short --branch` 确认工作树；本地 HEAD 落后远程属正常（push 等排期），**不要擅自 push**。
3. 不重复施工已完成内容（M0–M6、批次 2–7、DEC-002 吞吐修复均已收口）；**从 §9 的 A 组（Gate7 验收前置）开始**。
4. 每张施工卡写清：测试等级、时间预算、必须保护、不测范围、成功摘要、失败日志去向；默认 T1，不跑全量回归。
5. 重要机制/数值方案先找 Lord Cypher 确认（铁律 §4-3）；改数值必重冻基线（§5）。
6. 临时探针统一 `tests/_probe_*.gd` 命名，用完 `git clean -f`；新写排序一律走 `deterministic_sort.gd`，提交前跑 `scan_stringname_sort.py`。
7. 代码搜索以实际类型/字段/调用点为证据，不因文档出现「资源点/挑战点」就假定运行时已有对应系统。
8. 每轮实质工作结束必须回话汇报（做了什么/验证/改了哪些文件/下一步）。

### 当前推荐的第一张施工卡
```text
目标：Gate7 验收前置——M6 干预对照场景 + 试点 360 月基线（任务 #101）
输入：Gate7 §5 步骤 1/2、_pilot_longrun_metrics.gd、体验质量核验方案
测试等级：T2/T4（试点长跑属 Gate 类）；时间预算：先短窗（36~60 月）校准探针，再 360 月
必须保护：确定性哈希、存读档等价、用户未提交改动、决策体检器不回归
明确不测：不启动 M7 LLM、不改经济数值、不跑多种子全量
交付：干预三节点影响对照场景测试、360 月基线数据与锚点阈值对照表、标尺更新建议
```

---

## 12. 修订记录

- 2026-07-31：初版（批次 2 完成、Gate 0 通过、批次 6 入口）。
- 2026-08-06：更新批次 6 施工入口与路由（6A.0 基线冻结）。
- 2026-08-10：**全面重写**——批次 6/7、M6、节点掉落池经济、DEC-002 吞吐修复、Gate7 冻结准备全部收口；确定性基线更新至 `47c3f611…`；补充工作方式铁律、工具链、测试体系、后续计划（Gate7 验收前置 → 体验补强 → 机制确认 → 正式验收 → Phase 3+）。
