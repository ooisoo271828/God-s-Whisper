# Codex 混合模型 Gate 0 验收记录

> 状态：Gate 0 验收通过
> 版本：v1.0
> 验证日期：2026-08-06
> 最终确认：项目负责人已在重启后的 Codex Desktop 新任务中完成复验并明确确认通过
> 规则所有者：[`Codex Sol/Luna 混合模型协作白皮书`](Codex混合模型协作白皮书.md)

## 1. 验收目标

验证以下工作形态真实生效，而不是只存在于配置文件：

- Sol Medium 主线程负责分类、方案、风险、复核和最终验收；
- Luna High `worker` 负责边界明确的常规执行；
- Luna Max `worker_max` 负责大规模或失败敏感、但已定案的执行；
- 最多同时运行两个执行代理；
- 子代理继承父任务的权限/沙箱约束；
- 主线程独立复核子代理结果。

## 2. 环境

| 项 | 值 |
| --- | --- |
| 客户端 | Codex Desktop for Windows |
| Codex CLI | `0.147.0-alpha.1.2` |
| 主线程 | `gpt-5.6-sol` / `medium` |
| 工作区 | `E:\VibeCoding\God's Whisper` |
| 用户配置 | `C:\Users\Administrator\.codex\config.toml` |
| 代理文件 | `~/.codex/agents/worker.toml`、`worker-max.toml` |
| 模型目录 | 本机缓存包含 Sol、Terra、Luna |
| 多代理功能 | `stable = true` |

## 3. 根因

原 `config.toml` 已正确设置：

- `default_subagent_model = "gpt-5.6-luna"`；
- `default_subagent_reasoning_effort = "high"`；
- `max_concurrent_threads_per_session = 2`；
- `worker.toml` 和 `worker-max.toml` 也存在且模型/档位正确。

但用户配置缺少最新 Codex 配置契约要求的显式自定义角色声明。仅将 TOML 文件放入 `~/.codex/agents/` 不足以完成可靠注册；必须在主 `config.toml` 中为角色声明 `description` 和 `config_file`。

## 4. 修复

在 `[agents]` 通用配置之后增加：

```toml
[agents.worker]
description = "Execution-focused agent for bounded implementation, mechanical edits, commands, and targeted regression tests after the primary thread has resolved decisions."
config_file = "./agents/worker.toml"

[agents.worker_max]
description = "High-effort execution agent for bounded, large, or failure-sensitive implementation and regression work."
config_file = "./agents/worker-max.toml"
```

未修改模型、推理档位、权限模式、并发上限或代理职责边界。

## 5. 已完成验证

### 5.1 配置与模型可用性

- 新 Codex CLI 进程成功解析更新后的用户配置；
- 模型缓存中存在 `gpt-5.6-sol`、`gpt-5.6-terra`、`gpt-5.6-luna`；
- 临时只读 Luna 会话真实显示 `model: gpt-5.6-luna`，并返回 `LUNA_OK`。

### 5.2 Sol 主线程 → Worker

新启动的临时主会话显示：

- 主线程：`gpt-5.6-sol` / `medium`；
- 子线程元数据：`agent_role=worker`；
- 子线程模型：`gpt-5.6-luna`；
- 子线程档位：`high`；
- 只读任务返回项目版本 `0.5.10-m4`，主线程汇总为 `WORKER_E2E_OK`。

### 5.3 Sol 主线程 → Worker Max

新启动的临时主会话创建的子线程元数据显示：

- `agent_role=worker_max`；
- `model=gpt-5.6-luna`；
- `effort=max`；
- 主线程汇总为 `WORKER_MAX_E2E_OK`。

### 5.4 两个 Worker 并发

同一 Sol Medium 父线程创建两个独立子线程：

| 子线程 | 角色 | 模型 | 档位 |
| --- | --- | --- | --- |
| `019fd522-5757-7ed0-ac0f-f428ee2a847e` | `worker` | `gpt-5.6-luna` | `high` |
| `019fd522-3d31-7f90-94ef-8ca179b9cca4` | `worker` | `gpt-5.6-luna` | `high` |

子线程数为 2，主线程等待两者后返回 `CONCURRENCY_2_OK`。

### 5.5 权限继承

临时父会话使用 `read-only` 沙箱；子代理的 PowerShell 执行没有绕过 Windows 沙箱。这证明代理不能通过委派获得超过父任务的权限。

## 6. 已知噪音与非阻塞项

- 修复前已打开的桌面任务曾保留创建时的旧代理目录并拒绝 Luna；这说明代理配置不会在旧任务中热重载，变更后必须重启客户端并新建任务。
- 新 CLI 会话的自动编排曾先尝试一次不受支持的显式 Luna 模型覆盖，返回“Available models: Sol, Terra”；随后通过已注册的自定义角色成功创建 Luna 子线程。日常调用应优先指定 `agent_type=worker/worker_max`，不额外传显式 `model` 覆盖。
- Windows `read-only` CLI 沙箱无法启动 Microsoft Store 版 PowerShell，但不影响模型路由元数据验证；桌面端工作流已在重启后的新任务中完成最终复验。
- 插件图标路径和 `defaultPrompt` 数量警告与本次模型路由无关。

## 7. 桌面端最终复验结果

- 已完全退出并重启 Codex Desktop，并在新任务中执行复验；
- 新任务中的混合模型委派与主线程复核流程运行正常；
- 项目负责人已明确确认 Gate 0 验收通过；
- Gate 0 正式关闭，后续工作转入 Gate 1 基线收口。

## 8. 变更记录

| 日期 | 版本 | 变更 |
| --- | --- | --- |
| 2026-08-06 | v1.0 | 项目负责人确认重启后的桌面端新任务复验通过；Gate 0 正式关闭，下一工作起点切换至 Gate 1 |
| 2026-08-06 | v0.9 | 记录根因、显式角色注册修复、Luna 直连、Worker High、Worker Max、两 Worker 并发与权限继承证据；等待桌面端重启后最终复验 |
