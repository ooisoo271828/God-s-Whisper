# 数据目录

本目录保存版本化静态定义与场景配置：

- `tables/`：适合批量扩展和表格编辑的 CSV；
- `scenarios/`：地图、人物、宗门及固定测试场景 JSON；
- `data_manifest.json`：已启用的配置清单、schema 版本、加载顺序、主键、引用和文件哈希入口。

运行状态不得回写本目录。单局事实只保存在 `WorldState` 和存档中。

## 历法表

`tables/calendar_years.csv` 和 `tables/calendar_months.csv` 固化了香港天文台 1984 甲子年正月初一至 2043 癸亥年末的真实农历月序。生成工具为 `tools/generate_calendar_tables.ps1`，输入是天文台 1984—2044 逐日文字对照表；2044 正月初一只用于确定六十年模板的最后一日。

运行时不访问网络，也不使用公历年作为世界显示；只读取已纳入版本控制的 CSV。

## 配置启动规则

所有清单内文件必须先通过 SHA-256、字段 schema、类型、主键和引用校验，然后才能创建 `WorldState`。数据错误时必须整体失败，不使用默认值或忽略错误行。
