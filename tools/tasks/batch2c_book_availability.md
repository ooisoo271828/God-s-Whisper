# Luna Worker 任务卡：批次 2C 实体功法书可获得性闭环

## 目标

在不扩张到批次 2E“跨地点寻书规划”的前提下，修复现有自动流程看不见眼前实体功法书的问题，并补充一个精简专项验收。

## 权威语义

- 掌握功法卷章必须经过：实体书存在 + 合法物理访问 + 完成耗时研读；设计表、传承分配或认知本身不得自动授予掌握。
- 合法物理访问与 `CultivationProgressionService._item_accessible` 保持一致：
  1. 书由人物本人持有；
  2. 书位于人物当前地点；
  3. 书在容器中，且该容器由人物本人持有或位于人物当前地点。
- 远处的书不可研读。组织分配的传承书也必须满足上述物理访问；不得实现隔空访问。
- 确定性选择：候选物品按 runtime_id 升序、卷章按书中既有顺序；若 `assigned_inheritance_item_runtime_id` 对当前人物可访问且可研读，可优先选它，但不是必须。
- 不新增捡取、交易、跨地点寻书、传闻或路线规划；这些属于后续批次或既有系统。

## 允许修改

- `src/sim/planning/strategy_legality_filter.gd`
- `src/sim/systems/phases/job_scheduler.gd`
- `tests/unit/test_batch2c_book_availability.gd`（新建）
- `tests/batch2c_test_runner.gd`（新建）

不得修改其他文件。不得改现有未提交文档。

## 实现要求

1. `StrategyLegalityFilter` 的 `study_technique` 合法性不得只扫描人物私有物品；应按权威语义扫描当前可访问实体书。
2. `JobScheduler._select_study_target` 使用相同访问语义，不得出现合法性判断通过、正式启动却因目标选择不一致失败的情况。
3. 两处均排除已被活跃 trade/job 预留的物品，并保留既有道途兼容、未掌握和境界可达约束；如调度器原本缺少境界约束，请补齐使其与合法性/正式 `start_study` 一致。
4. 保持确定性；避免修改共享存档结构、配置、清单、哈希版本与无关代码。

## 精简专项验收

新测试至少证明：

- 默认建局的批次 2B 书是实体书，设计数据不会自动成为人物掌握卷章。
- 兼容人物与书不在同地点且未持有时，`study_technique` 合法性被拒绝，正式 `start_study` 也被拒绝。
- 将同一本书置于人物当前地点后（可使用正式世界移动/物品保管接口搭建测试前置状态），合法性放行，调度器能选中该书卷章，并通过正式研读 Job 结算最终掌握；允许按既有 90% 规则重试一次或少量固定上限，不能直接写 mastered 状态来伪造成功。
- 书在人物持有容器或同地点容器中时至少验证一种容器访问路径。
- 现有组织传承测试 `test_m49_population_recruitment.gd` 与写书测试 `test_m45_technique_jobs.gd` 纳入 2C runner，以复用证据，不重复大段测试。

`tests/batch2c_test_runner.gd` 只运行：新 2C 专项、M4.5 功法 Job、M4.9 人口/传承，以及直接受影响且必要的规划/调度专项（若存在）。不要运行全量 42 套。

## 验证

- 查找 Godot 可执行文件并运行 `tests/batch2c_test_runner.gd`。
- 报告命令、退出码、通过/失败摘要。

## 交付格式

PatchOnly：输出可应用的 unified diff，并简述设计、测试结果、已知未覆盖边界。不要声称最终验收通过，最终验收由 Sol 完成。
