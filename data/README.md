# 数据目录

本目录保存版本化静态定义与场景配置：

- `tables/`：适合批量扩展和表格编辑的 CSV；
- `scenarios/`：地图、人物、宗门及固定测试场景 JSON；
- `data_manifest.json`：已启用的配置清单、schema 版本、加载顺序、主键、引用和文件哈希入口。

运行状态不得回写本目录。单局事实只保存在 `WorldState` 和存档中。

## 历法表

`tables/calendar_years.csv` 和 `tables/calendar_months.csv` 固化了香港天文台 1984 甲子年正月初一至 2043 癸亥年末的真实农历月序。生成工具为 `tools/generate_calendar_tables.ps1`，输入是天文台 1984—2044 逐日文字对照表；2044 正月初一只用于确定六十年模板的最后一日。

运行时不访问网络，也不使用公历年作为世界显示；只读取已纳入版本控制的 CSV。

## M1—M4 批量定义

- `tables/realms.csv`：胎息、练气、筑基、紫府四个境界；
- `tables/paths.csv`：六条道途及其在当前场景中的最高开放境界；
- `tables/life_axes.csv`：M2 人生主轴定义；
- `tables/long_term_goal_types.csv`：M2 长期目标类型；
- `tables/planning_strategies.csv`：M2.3—M2.5 有界候选策略、目标/议题领域、瓶颈、近期步骤类型及人格评分权重，包含伤势恢复和资源缺口策略；
- `tables/wilderness_challenges.csv`：M2.6 野外挑战地点、难度、撤退/伤势/致死门槛、工作量和奖励引用；
- `tables/cultivation_substages.csv`：M4.1 初期、中期、后期三个通用小阶段；
- `tables/technique_definitions.csv`、`tables/technique_chapters.csv`：M4.1 六道途功法与实际卷章；
- `tables/territory_production.csv`：M4.2 贫瘠、普通、富饶三档产出和距离损益；
- `tables/item_definitions.csv`：挑战掉落、功法书、灵石、储物袋与阵基的堆叠/容器/卷章能力；
- `tables/organization_position_definitions.csv`：M3.1 静态职位、细分权限、管理支持、代行能力和席位上限；
- `tables/organization_affair_domains.csv`：M3.2 六类宗门事务、读取权限和稳定顺序；
- `tables/organization_decision_definitions.csv`：M3.3 决议候选、权限、预算、管理工期和预留期限；
- `tables/organization_task_templates.csv`：M3.4 统一任务模板、发布方式、权限、席位、奖励与评价规则；
- 后续技能、道具物品、Job、伤势、野外挑战和掉落表继续使用 CSV；
- 地图、地点、路线、人物、人格基底、宗门、领地、初始物品和职位报告组合关系统一进入 `scenarios/*.json`。

## 配置启动规则

所有清单内文件必须先通过 SHA-256、字段 schema、类型、主键和引用校验，然后才能创建 `WorldState`。数据错误时必须整体失败，不使用默认值或忽略错误行。
