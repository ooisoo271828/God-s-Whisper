# Luna Worker 任务卡：批次 2B 书籍实例建局

## 目标

返回完整 unified diff：让已正式导入的 124 本批次 2 功法书在默认建局中各生成一个确定性、未归属的地点物品实例；同步配置与建局专项测试。

## 允许路径

- `src/sim/bootstrap/world_bootstrap_service.gd`
- `tests/unit/test_config_service.gd`
- `tests/unit/test_world_bootstrap_service.gd`
- `tests/unit/test_project_bootstrap.gd`
- `tests/batch2b_test_runner.gd`

禁止修改其他文件，不得修改 manifest、CSV、突破服务、规划、存档/hash schema、现有用户未提交文件或 project.godot。

## 已确认基线

- manifest data_version=`inc2.2b.0`，文件数 22。
- technique_definitions=130，technique_chapters=137，item_definitions=182。
- stage_book_pool_entries=120，minor_breakthrough_requirements=12，major_breakthrough_recipe_entries=42。
- 新书 item ID 统一前缀 `item_book_b2_`，恰 124 条，item_category=`technique_manual`，每条有一个 content chapter。
- 现有默认建局生成 97 个物品，world_bootstrapped 事件 ID=455，next_runtime_id=456。

## 建局契约

1. 保留现有场景 initial_items、通用突破材料加速发放和六道途基础功法书发放的逻辑与顺序。
2. 在这些现有物品全部创建之后，调用独立私有函数追加批次2书籍实例。
3. 从 catalog 的 item_definitions 选择 item_id 以 `item_book_b2_` 开头且 category 为 technique_manual 的定义，按 item_id 字典序排序，必须得到 124 条；不要从阶段池推导，因为40本低阶书不在阶段池但仍需建局。
4. 使用 bootstrap 已排序的 location entries（按 location_id），按书籍索引对地点数量取模，稳定轮转放置；不要使用随机数。需要时调整 `_build_initial_items` 参数以接收 location entries。
5. 每本书：allocate_runtime_id；definition_id 对应书定义；quantity=1；location_runtime_id 对应稳定地点；owner=0；claimant_kind=unowned、claimant_runtime_id=0；从定义复制 is_stackable/max_stack/container_capacity/content_chapter_ids；created_sim_tick=当前 tick；加入 world_state.items，失败追加明确 error。
6. 不自动让人物持有或掌握这些书；不生成额外副本；不修改组织传承或写书逻辑。
7. 成功建局预期：items=221；world_bootstrapped event ID=579；next_runtime_id=580。旧人物、地点、组织运行ID必须不变。

## 测试修改

- `test_config_service.gd` 更新 data_version、file count 和六张表精确行数，并检查三个新 catalog file 存在。
- `test_project_bootstrap.gd` 更新 data_version 期望；不要改其他版本契约。
- `test_world_bootstrap_service.gd` 更新 item/event/allocator期望，并聚合验证恰124个 `item_book_b2_` 实例、定义唯一、均由合法地点保管、unowned、含章节；保持倒序场景状态哈希一致性。
- 新增 `tests/batch2b_test_runner.gd`，只运行以上三个 suite，输出 `PASS: Batch 2B config and bootstrap suites.` 或聚合失败。

## 测试等级与预算

```text
测试等级：T2
时间预算：5分钟内
必须保护：配置清单/引用、124书实例、不自动掌握/持有、旧对象运行ID、排序独立状态哈希
明确不在Worker运行：全量42套T3、长期模拟
```

允许命令：

```text
tools/run_tests.cmd <Godot路径> res://tests/batch2b_test_runner.gd
```

PatchOnly 环境无法运行时明确报告，由 Sol 应用后执行。不得擅自运行全量回归。

## 最终报告

摘要、五个补丁路径、执行/未执行测试、残余风险、完整 unified diff。
