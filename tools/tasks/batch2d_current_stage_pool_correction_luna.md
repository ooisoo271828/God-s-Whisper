# Luna CLI Worker 任务卡：批次 2D 当前阶段书库纠偏

## 目标

提供完整 unified diff，纠正阶段书库的选书语义，并同步修正批次 2D 代码命名与聚焦测试。Luna 只提补丁，Sol 审查、应用、重新生成正式数据并验收。

## 已确认设计

- `target_realm_id` 表示本池服务的突破目标；池内功法必须来自目标境界的前一境界，也就是角色当前境界。
- 升练气池使用胎息书；升筑基池使用练气书；升紫府池使用筑基书。
- 每池仍为 10 本：本道途 6 本 + 共享 4 本；共 12 池、120 条池记录。
- 突破资格线是当前阶段池内至少 4 门不同功法；4 门不是学习上限，达到 4 门后仍可继续研读池内其余功法。
- 124 本书籍定义保持不变；只纠正 `data/design/stage_book_pools.csv` 的池成员。

## 修改要求

1. 机械重建 `data/design/stage_book_pools.csv` 的 120 行成员：对每个 `(path_id,target_realm_rank)`，前 6 行按 `technique_books_design.csv` 原顺序选择同一道途、`realm_rank=target_realm_rank-1` 的 6 本；后 4 行选择 `path_id=shared`、同一前置境界的 4 本。保留原路径顺序、池顺序、`pool_index=1..10`；`stage_name`继续表示“升目标境界”。
2. `tools/generate_batch2_books.ps1` 将阶段池书籍校验改为 `book.RealmRank == targetRank - 1`，并明确拒绝不存在前置境界的目标池。
3. `tools/test_batch2_books_generator.ps1` 增加聚合检查：每条输出池记录引用的 technique.realm_id 的 rank 必须比 `target_realm_id` 小 1；保持现有数量、6+4、确定性和坏输入检查。
4. `src/sim/characters/cultivation_progression_service.gd` 保留按下一境界定位过渡池的正确机制，但将 `_stage_pool_technique_ids`、`_mastered_target_pool_techniques` 等误导命名改为清楚表达“突破过渡池/当前阶段已掌握”。逻辑仍去重、按 sort_order 取前4，并记录实际组合。
5. 更新 `tests/unit/test_batch2d_realm_technique_gate.gd` 与 `tests/unit/test_m47_realm_breakthrough.gd` 的语义和断言：胎息→练气使用胎息池书，练气→筑基使用练气池书，筑基→紫府使用筑基池书；3拒绝、4接受、重复/异阶段/异道途不计继续成立。

## T2范围

本卡只负责生成源、生成器聚合测试、2D运行逻辑命名和相邻测试。不要实施2E规划/UI，不修改存档schema、版本号、manifest结构、突破材料或数模。

## 约束

- 只返回 unified diff，不直接写工作区。
- 不修改任何 Docs 或未列出的文件。
- 不运行长期/全量回归。
- 保留现有未提交内容，不格式化无关区域。
