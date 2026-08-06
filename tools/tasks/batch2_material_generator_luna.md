# Luna Worker 任务卡：批次 2A 材料候选生成链

## 目标

提交可直接审查的 unified diff，实现批次 2A 材料候选生成器与 T1 精简验收脚本。

## 允许路径

- `tools/generate_batch2_materials.ps1`
- `tools/test_batch2_materials_generator.ps1`

不得修改其他文件；不得进入 manifest、Godot runtime 或现有未提交文档。

## 输入与输出

读取：

- `data/design/minor_breakthrough_materials.csv`：12 行。
- `data/design/major_breakthrough_materials.csv`：32 行。
- `data/design/major_breakthrough_recipes.csv`：42 行、12 个配方。
- `data/tables/paths.csv`、`data/tables/realms.csv`：引用与境界上限权威表。

生成器接口风格参照 `tools/generate_batch2_books.ps1`，支持可选输入路径和 `OutputDir`，默认写入 `data/generated/batch2`。完整校验通过后才写入；UTF-8 无 BOM；确定性排序；先写安全暂存目录，再替换以下五个材料专用文件，不得覆盖功法书输出：

1. `minor_breakthrough_material_definitions.csv`：12 行。列为 `item_id,display_name,item_category,is_stackable,max_stack,container_capacity,content_chapter_ids,description`。ID 为 `item_breakthrough_b2_<material_key 去掉 minor_ 前缀>`；类别 `breakthrough_material`；堆叠 `true`；上限 99；容量 0；章节字段空。
2. `major_breakthrough_material_definitions.csv`：32 行。同列。ID 为 `item_realm_material_b2_m<三位 code>`；类别 `realm_breakthrough_material`。
3. `minor_breakthrough_requirements.csv`：12 行。列为 `path_id,realm_id,material_item_id,quantity,sort_order`；数量 1。
4. `major_breakthrough_recipe_entries.csv`：42 行。列为 `recipe_id,path_id,target_realm_id,recipe_index,material_item_id,quantity,sort_order`；配方 ID 为 `recipe_b2_<path_id 去掉 path_ 前缀>_r<目标 rank>`；数量 1。
5. `material_id_map.csv`：44 行。列为 `source_kind,source_key,source_name,item_id,sort_order`，包含 minor 与 major 两类。

## 实现约束

- 校验精确计数、必填字段、标识符格式与所有唯一性。
- path/realm 必须存在；路径显示名、realm rank/id/display 必须一致。
- 小突破材料按每条道途覆盖 `r1..(max_realm_rank-1)`，共 12 条。
- 高阶材料 code 必须恰为 `001..032` 且唯一。
- 大突破共 12 个配方；每方 3 或 4 项；`recipe_index` 从 1 连续；材料引用存在；目标境界不得超过 path 上限。
- 生成的 44 个 item ID 全局唯一。
- 校验失败不得留下部分正式输出。
- 不执行删除、回滚、暂存、提交或推送。

## 测试等级与预算

```text
测试等级：T1
时间预算：2 分钟内
本轮必须保护：五文件计数与关键语义、引用闭合、ID、两次生成逐文件 hash 相同、损坏配方失败且无部分正式输出、临时目录安全清理
本轮明确不测：manifest/runtime、Godot 全量 42 套回归、存档/hash 主链、长期模拟
成功摘要格式：PASS checks=<聚合检查数> elapsed_ms=<耗时>
失败日志去向：控制台
Luna 是否允许修改测试，以及允许路径：只允许新增 tools/test_batch2_materials_generator.ps1
```

测试采用约 15–25 个聚合语义检查，不逐行制造数千断言。使用两个独立输出目录验证逐文件 hash 确定性；构造一个损坏的配方输入验证失败与无部分材料输出；临时目录必须限定在系统临时目录下并在 `finally` 清理。

## 允许执行的命令

```text
pwsh -NoProfile -File tools/test_batch2_materials_generator.ps1
```

不得运行项目全量回归或长期模拟。

## 最终报告格式

```text
摘要：
变更文件或补丁涉及路径：
验证命令与结果：
执行的测试等级和耗时：
明确未运行的更高等级测试：
未完成事项：
残余风险：
完整 unified diff：
```
