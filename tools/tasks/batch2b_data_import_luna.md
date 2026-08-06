# Luna Worker 任务卡：批次 2B 正式数据导入工具

## 目标

提供完整 unified diff，实现可重复、失败可回滚的正式数据导入脚本及 T1 聚合测试。Luna 只返回补丁，不直接修改工作区。

## 允许路径

- `tools/integrate_batch2_data.ps1`
- `tools/test_batch2_data_integration.ps1`

禁止修改其他文件，尤其不得直接修改 `data/tables/`、`data/data_manifest.json`、Godot runtime、现有测试或未提交文档。

## 正式导入契约

脚本参数至少支持 `FormalDataDir`、`CandidateDir`、`ManifestPath`，默认指向本仓库 `data/tables`、`data/generated/batch2`、`data/data_manifest.json`，从而可在 TEMP 副本中测试。

1. 合并 `technique_definitions.csv`：保留现有非候选主键，候选 124 行按 `technique_id` 幂等替换/追加；正式结果当前应为 130 行。
2. 合并 `technique_chapters.csv`：同理；当前应为 137 行。
3. 合并 `item_definitions.csv`：候选来源为书籍 124、小突破材料 12、高阶材料 32；当前正式结果应为 182 行。
4. 复制并正式化三张关系表：
   - `stage_book_pool_entries.csv` 120 行；
   - `minor_breakthrough_requirements.csv` 12 行；
   - `major_breakthrough_recipe_entries.csv` 42 行。
5. `data_manifest.json` 的 `data_version` 更新为 `inc2.2b.0`。
6. manifest 新增或幂等替换三个 CSV 定义，load_order 分别 55、56、57，schema_version=1：
   - stage pool 列：pool_id,path_id,target_realm_id,pool_index,book_item_id,technique_id,origin,sort_order；主键 pool_id+pool_index；origin 枚举 path/shared；外键 path_id->paths.path_id、target_realm_id->realms.realm_id、book_item_id->item_definitions.item_id、technique_id->technique_definitions.technique_id。
   - minor requirement 列：path_id,realm_id,material_item_id,quantity,sort_order；主键 path_id+realm_id；quantity int min1；外键到 paths、realms、item_definitions。
   - major recipe entries 列：recipe_id,path_id,target_realm_id,recipe_index,material_item_id,quantity,sort_order；主键 recipe_id+recipe_index；quantity int min1；外键到 paths、realms、item_definitions。
7. 重算 manifest 中所有已声明文件的 SHA-256；JSON 输出必须 UTF-8 无 BOM、稳定格式和稳定顺序。

## 必须先校验后写入

- 候选精确计数与表头；候选/正式主键合法且合并后唯一。
- 130/137/182 与 120/12/42 当前精确结果。
- chapter->technique、item content_chapter_ids、stage pool 四类引用、两类材料关系引用全部闭合。
- 每个阶段 pool 恰 10 行、6 path + 4 shared、序号1..10；12个 pool。
- 12个大突破配方、每方3或4项、序号连续。
- manifest 文件 ID、load_order 和新表定义不能重复或冲突。
- 所有输出先写仓库外或目标旁安全暂存；替换过程中失败必须恢复原文件；不得留下部分正式结果或暂存/备份目录。
- 不执行 git 删除、清理、回滚、暂存、提交或推送。

## T1 测试与预算

```text
测试等级：T1
时间预算：2分钟内
目标检查数：15—25个聚合检查
必须保护：当前合并计数、引用闭合、manifest三条schema/外键/hash、两次导入逐文件hash一致、损坏候选失败且TEMP正式副本字节不变、临时目录安全清理
明确不测：Godot加载、建局、存档/hash主链、全量42套回归、长期模拟
成功摘要：PASS checks=<n> elapsed_ms=<n>
```

测试只在系统 TEMP 下复制最小所需正式表、候选目录和 manifest；不得写真实 `data/`。第二次导入只检查幂等哈希，不重复完整语义矩阵。

## 允许执行

```text
pwsh -NoProfile -File tools/test_batch2_data_integration.ps1
```

## 最终报告

摘要、补丁路径、测试等级、实际/未执行命令、残余风险、完整 unified diff。
