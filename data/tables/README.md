# 六十甲子农历表来源

## 数据边界

- 模板起点：1984-02-02，即甲子年正月初一；
- 模板终点：2044-01-30之前，即⁃癸亥年最后一日；
- 合计：60年、742个农历月、21912天；
- 2044年正月初一只用于确定最后一个农历月的结束边界，不属于模板内容。

## 权威来源

原始逐日数据来自香港天文台「公曆與農曆日期對照表」纯文字版：

- 索引：<https://www.hko.gov.hk/tc/gts/time/conversion1_text.htm>
- 年表地址格式：`https://www.hko.gov.hk/tc/gts/time/calendar/text/files/T{year}c.txt`
- 生成输入范围：`T1984c.txt` 至 `T2044c.txt`。

项目不保存或发布这些原始逐日文件，只纳入由月界提取得到的项目历法表。

## 生成与校验

生成工具：`tools/generate_calendar_tables.ps1`。工具会验证每个公历年的逐日记录数、每个农历月的29/30日边界、每年12/13个月和61个新年边界。

当前生成结果的 SHA-256：

```text
calendar_years.csv  D0DBC3AF9539C6D3166273E94EDCF416255FCAE57D9F455F4B585AC901ED41AD
calendar_months.csv E336CA877CFCA347ABE36FE8C43357ABE07CAA21660B68392BD5D418EB30DFE9
```

运行时还会再次校验干支顺序、月序、闰月结构、月长、总月数和总天数；任一错误都会使模拟会话拒绝初始化。

## M2 人物规划表

- `life_axes.csv` 保存人生主轴稳定 ID、显示名和描述；
- `long_term_goal_types.csv` 保存长期目标类型、领域和描述；
- `planning_strategies.csv` 保存六类目标领域及特定议题的有限策略、瓶颈、步骤类型、合法性条件和人格评分权重；M2.4—M2.5 已加入伤势恢复与资源缺口策略；
- `wilderness_challenges.csv` 与 `item_definitions.csv` 保存 M2.6 环境挑战参数及真实掉落定义，挑战奖励使用清单外键引用物品；
- 三表均为可批量扩展的静态定义，运行中的人物主轴、目标、瓶颈、策略、计划步骤和承诺实例只保存在 `WorldState`；
- 人物场景 JSON 只引用表内稳定 ID，不复制显示文本或规则逻辑。

## M3 组织规划表

- `organization_position_definitions.csv` 保存职位稳定 ID、显示名、按 ID 排序的权限集合、管理支持、代行能力和席位上限；
- `organization_affair_domains.csv` 保存六类事务稳定 ID、显示名、读取权限和稳定顺序；
- `organization_decision_definitions.csv` 保存决议候选、所需权限、预算额度、管理工期和预留期限；
- `organization_task_templates.csv` 保存统一任务模板、默认发布方式、发布权限、参与席位、基础奖励和评价规则；
- 运行中的真实任职、职位渠道报告、宗门议题、决议、四类预留、候选和解释只保存在 `WorldState` 与存档中；
- 默认场景通过 `manager_position_id` 引用职位定义，并配置一本飞地功法书及对应资源物流报告，不复制权限或议题触发规则。

## M4 物质与传承表

- `cultivation_substages.csv` 保存三个通用小阶段及修为门槛；
- `technique_definitions.csv` 与 `technique_chapters.csv` 保存功法—道途—境界—卷章关系；
- `territory_production.csv` 保存丰度产率、具体产物周期和距离损益；
- `item_definitions.csv` 扩展为堆叠、容器容量和实际包含卷章的能力定义；
- 运行中的资源余额、产出余数、具体物品、交易报价和领地所有权只保存在 `WorldState` 与存档中。
