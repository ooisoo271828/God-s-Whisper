# M0 稳定 ID 与确定性随机服务说明

> 状态：已实施
> 算法版本：`pcg32-v1`
> 更新日期：2026-07-20

## 1. 目标

本模块为模拟世界提供两项确定性基础：

1. 所有静态定义和单局运行对象拥有稳定身份；
2. 同一根种子、同一随机流和同一调用顺序始终得到同一结果。

这是后续稳定排序、状态哈希、存档、回放、问题定位和多年回归测试的前提。

## 2. 静态定义 ID

设计师编辑的 Job、物品、技能、挑战和其他静态内容使用小写字符串 ID，例如：

```text
job_move_basic
challenge_wild_beast_01
item_beast_fang
```

当前格式契约：

- 长度 1—96 个字符；
- 首字符必须为 `a-z`；
- 其余字符只允许 `a-z`、`0-9` 和单个下划线；
- 不允许首尾下划线、连续下划线、空格、大写字母或中文；
- ID 一旦进入存档或对局，改名就是数据迁移，不是普通文案修改。

`data_manifest.json` 的文件 ID、历法 profile ID 以及 CSV schema 中声明为 `definition_id` 的字段都使用同一验证器。

## 3. 单局运行 ID

单局对象使用 `int64` 单调递增 ID：

- `0` 永久保留为无效 ID；
- 新对局从 `1` 开始分配；
- 人物、宗门、地点、物品实例、目标、策略、计划、Job、Command 和 Event 共用单局权威分配器；
- 存档保存「下一个可用 ID」，读档后继续递增；
- 不复用删除对象的 ID；
- 到达 `int64` 上限时返回无效 ID 并拒绝继续分配。

CSV 行号、数组下标、Godot 节点路径和随机 UUID 不得成为权威身份。

## 4. PCG32 v1

项目使用 PCG 64/32 XSH-RR 作为首版规则随机算法：

- 64 位内部状态；
- 64 位奇数增量选择随机序列；
- 每次输出一个 32 位无符号整数，在 GDScript 中以 `int` 的 `0—4294967295` 表示；
- 范围随机使用 rejection sampling，不用简单取模制造偏差；
- 算法名 `pcg32-v1` 进入查询快照和后续存档头。

直接 PCG32 黄金测试使用 `initstate=42`、`initseq=54`，前六个输出必须为：

```text
a15c02b7 7b47f409 ba1d3330 83d2f293 bfa4784b cbed606e
```

更换算法、位移实现、播种流程或范围采样规则时，必须新增算法版本，不得悄悄修改 `pcg32-v1`。

## 5. 根种子与具名流派生

每个具名流使用如下 UTF-8 文本进行 SHA-256：

```text
GodsWhisper|pcg32-v1|<root_seed>|<stream_name>
```

摘要的前 8 字节按小端序解释为 `initstate`，第 9—16 字节按小端序解释为 `initseq`。这个规则是存档兼容契约的一部分。

M0 固定创建九个流：

```text
world_generation
character_planning
personality
job_resolution
wilderness_challenge
organization
combat
information
presentation
```

具名流解决的是「无关系统之间不互相扰动」：

- UI 可以额外调用 `presentation`，但不会改变 `job_resolution`；
- 新增一次信息传播随机，不会改变野外挑战结果；
- 同一流内仍必须保持稳定调用顺序，不能依赖字典遍历、帧率或线程时机。

项目具名流黄金测试使用根种子 `271828` 和 `world_generation`，前六个输出为：

```text
b420f50d 02af5fdd 862d7dce 9c4d6664 834620f5 cc0c68a1
```

## 6. 随机流状态

随机状态快照包含：

```text
algorithm_version
root_seed
streams
  stream_name
    state
    increment
    draw_count
```

恢复时必须检查算法版本、根种子类型、九个固定流、奇数 increment 和非负调用次数。恢复采用先全量校验、后整体替换，错误快照不会留下一半新一半旧的流状态。

## 7. 当前测试

自动测试已覆盖：

- 运行 ID 从 1 开始、单调递增、恢复和上限耗尽；
- 静态定义 ID 正反例；
- PCG32 官方黄金序列；
- 项目具名流黄金序列；
- 同种子复现；
- `presentation` 与 `job_resolution` 隔离；
- 未知流拒绝；
- 随机状态快照恢复后继续序列一致；
- `WorldState`、`SimulationSession` 和只读查询接入。
