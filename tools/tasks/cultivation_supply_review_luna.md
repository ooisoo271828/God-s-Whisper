# 【已被 2F 收口替代】Luna Worker 只读复核：修炼物品持续投放数模

> 本卡保留作历史记录，不再作为执行规范。旧检查项使用了目标阶段/胎息基础书旧口径；当前结果以 `Docs/20_当前阶段/批次2F_长期调参与成长锚点验收记录.md` 和 `economy_model/output/cultivation_supply_checks.csv` 为准。

## 目标

只读复核 Sol 已实现的 `economy_model` 投放数模与生成结果。不得编辑文件，不得运行会重建输出的 `calculate.py`。

## 复核范围

- `economy_model/config/resource_nodes.csv`
- `economy_model/config/challenge_points.csv`
- `economy_model/config/cultivation_supply.csv`
- `economy_model/model/cultivation_supply.py`
- `economy_model/model/calculate.py`
- `economy_model/output/cultivation_*.csv`
- `economy_model/output/data.js`
- `economy_model/web/index.html`
- 对照 `data/design/minor_breakthrough_materials.csv`、`major_breakthrough_materials.csv`、`major_breakthrough_recipes.csv`、`technique_books_design.csv` 与 `data/tables/stage_book_pool_entries.csv`。

## 必查项

1. 30 年晋升累计数确实先除以 30；三档小材料年需求为约 4/1.3333/0.2667，大材料为约 3.75/2.0513/0.5333。
2. 供给覆盖为小材料 1.50、大材料 1.25；来源只有资源点和挑战点，且占比和为 1。
3. 正式数量为小材料 12、大材料库 32、书 124；阶段池为 12 池/120 项/84 本去重，胎息 40 本未误算成突破阶段池。
4. 资源点年有效次数为 A 26.325、B 54.6、C 140.4；挑战点约 A 5.4、B 15.6、C 58.5。
5. 20 个独立来源概率全部不超过 0.35，最高约 0.098765；不把三类物品概率相加后误判。
6. 三档阶段池凑齐 4 本约 9.20/16.10/29.44 年；`checks.csv` 全 PASS。
7. `data.js` 包含四组新增数据；网页含 15 个 section，新增区引用的字段均存在；指出明显脚本或模型缺陷。

## 测试等级

T1 只读聚合复核。允许 `Import-Csv`、`Get-Content`、`rg`、`git diff --check` 等只读命令；不运行 Godot、长期模拟或全量回归。

## 报告

给出 PASS/FAIL、关键实测值、发现的问题与残余风险。无补丁，不得宣称最终验收通过。
