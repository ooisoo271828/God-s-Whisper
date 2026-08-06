# Codex CLI Worker 通道正式验收记录

> 验收日期：2026-08-06  
> 结论：通过（默认生产通道为 `PatchOnly`）  
> 适用范围：增量批次 2—6 的 Sol 主线程 + Luna CLI Worker 协作

## 1. 交付物

- `tools/run_luna_worker.ps1`：Worker 启动、预检、证据采集和范围保护。
- `tools/test_luna_worker_wrapper.ps1`：不调用模型的离线端到端自检。
- `tools/luna_worker_task.template.md`：标准任务卡模板。
- `tools/luna_worker_acceptance_task.md`：后续变更后的可重复验收任务卡。
- `tools/manage_hybrid_model.ps1` 与根目录三个中文 `.cmd`：面向非技术用户的开启、关闭和状态查询入口。

本次没有修改或覆盖验收前已经存在的未提交文档和代码。

## 2. 生产模式

默认使用 `PatchOnly`：Luna 在只读沙箱中研究、实现并输出 unified diff，Sol 审查后使用受控补丁落盘，再独立运行验证。

本项目当前环境中，`tools/run_luna_worker.ps1` 是 Luna 的唯一生产入口。不得通过 Codex 桌面子代理调度器、内置 `spawn_agent`、桌面 `worker` 或 `worker_max` 尝试调用 Luna；该路径已重复返回模型不可用。文档中的 `worker` / `worker_max` 在当前阶段只表示任务职责与 High / Max 努力度，由 CLI Wrapper 映射执行。CLI 预检或正式调用失败时，不得回退重试桌面 Luna 通道。

当前桌面环境中的嵌套 Codex CLI 即使显式指定 `workspace-write`，Luna 的 `apply_patch` 仍会被下层运行时判定为只读。因此 `WorkspaceWrite` 仅作为未来运行时修复后的兼容入口保留，不作为当前批次的默认生产路径，也不得使用危险的 sandbox/approval 绕过参数。

脚本退出码 0 只表示 CLI 传输、证据落盘和文件范围检查通过；不表示 Luna 的任务结论已经获得 Sol 验收。Sol 必须读取 `last-message.md`、审查补丁并重新验证。

## 3. 安全边界

- 精确固定模型 `gpt-5.6-luna`，推理等级只允许 `High` 或 `Max`。
- 默认 `PatchOnly`，实际 CLI 沙箱为 `read-only`。
- 写模式必须声明 `AllowedPath`；末尾 `/` 或 `\` 才表示目录后代范围。
- 执行前后对全部 Git 已跟踪文件和未忽略的未跟踪文件计算 SHA-256 指纹。
- 能识别新建、删除、修改，以及 Luna 对执行前已经脏的文件进行二次修改。
- 越界只报告并返回 30，绝不自动回滚、清理、暂存或提交。
- 证据目录默认位于系统临时目录；显式目录不得位于仓库内或 reparse-point 路径下。
- 自动避开 WindowsApps 中不可由子进程启动的 Codex/pwsh 路径，优先使用系统 PowerShell 5.1 和 `%LOCALAPPDATA%\OpenAI\Codex\bin` 中的真实 CLI。
- 任务正文通过 UTF-8 标准输入传入，不依赖 shell 参数转义。
- 本地硬开关默认按关闭处理；状态缺失、损坏或明确关闭时，真实 Worker 调用返回 13，预检仍可执行。

## 4. 验收结果

### 4.1 离线端到端自检

Windows PowerShell 5.1：29/29 断言通过，不调用真实模型。

覆盖内容：

- 精确文件与目录范围规则；
- `..` 路径拒绝；
- WindowsApps PATH 排除；
- Git 可见文件修改和 Unicode 文件识别；
- Unicode 多行任务经 stdin 完整传递；
- 写模式缺少 `AllowedPath` 时提前失败；
- 仓库内证据目录拒绝；
- 假 CLI 预检不触发 `exec`；
- PatchOnly 正常证据链；
- 合法目录写入通过；
- 越界写入返回 30 并生成 `scope-violations.json`；
- 成功和失败路径均恢复父进程 PATH。

### 4.2 真实 CLI 预检

- 结果：`preflight_passed`，退出码 0。
- CLI：`codex-cli 0.147.0-alpha.1.2`。
- 实际路径：`%LOCALAPPDATA%\OpenAI\Codex\bin\68de26ad08be95cd\codex.exe`。
- 登录状态检查通过。
- 未触发模型调用。

### 4.3 第一次真实 Luna 审查

通道执行成功且工作区变化为 0。Luna 发现三项缺陷：脚本级 `ValidateSet` 绕过稳定退出码、内部异常误归类为输入错误、仓库内证据目录可能污染指纹。Sol 接受结论并修复，同时增加 reparse-point 目录拒绝。

### 4.4 第二次真实 Luna 复验

- 模型：`gpt-5.6-luna`。
- 推理等级：`High`。
- 模式：`PatchOnly`，实际沙箱 `read-only`。
- CLI 进程退出码：0。
- Wrapper 退出码：0。
- Git 可见变化：0。
- 范围违规：0。
- Luna 最终标记：`LUNA_CLI_WORKER_ACCEPTED`。
- Luna 结论：未发现高严重度缺陷，unified diff 为空。
- 证据目录：`C:\Users\Administrator\AppData\Local\Temp\luna-worker-formal-recheck-1f6ea7f67e0d41a591470c11d989b938`。

Luna 所在的只读执行环境未获准启动离线测试命令；该项由 Sol 在同一版本文件上独立执行并取得 29/29 通过结果，因此不构成验收缺口。

### 4.5 批次 2A 实战复验与入口修复

批次 2A 材料工具派发时发现：脚本顶层参数 `WorkDir` 有默认值，但通过 `@PSBoundParameters` 转交内部函数时，未显式传入的默认参数不会进入 splat，导致内部 `WorkDir` 为空。已为内部入口补上同一默认值。

修复后使用 Windows PowerShell 5.1 重跑离线验收：`PASS: 31 offline assertions. No model was called.`；随后 Luna 以 `PatchOnly/read-only` 完成正式实现任务，Wrapper 结果为 `passed`、退出码 0、工作区变化 0、范围违规 0。该问题证明默认参数路径也必须包含在通道离线回归中。

## 5. 标准使用方式

预检（不调用模型）：

```powershell
& .\tools\run_luna_worker.ps1 -Mode ReadOnly -PreflightOnly
```

常规实现任务：

```powershell
& .\tools\run_luna_worker.ps1 `
  -TaskFile .\path\to\task.md `
  -Mode PatchOnly `
  -Effort High `
  -AllowedPath @('src/exact_file.gd', 'tests/unit/')
```

重新验收通道：

```powershell
& .\tools\run_luna_worker.ps1 `
  -TaskFile .\tools\luna_worker_acceptance_task.md `
  -Mode PatchOnly `
  -Effort High `
  -AllowedPath @('tools/run_luna_worker.ps1', 'tools/test_luna_worker_wrapper.ps1', 'tools/luna_worker_task.template.md')
```

每次运行后，Sol 必须检查终端输出中的证据目录，至少读取 `metadata.json`、`last-message.md` 和补丁内容；修改任务还要重新检查 `git diff` 并执行任务卡指定的测试。

测试工作的等级、预算、精简原则和 Sol/Luna 分工统一遵循 [`原型阶段敏捷测试规范`](原型阶段敏捷测试规范.md)。Luna 默认承担边界明确实现中的最小专项测试、fixture、批量校验和失败日志分析；不得未经施工卡授权自行升级为全量回归或长期模拟。

## 6. 稳定退出码

- `0`：通道、证据和范围检查通过，等待 Sol 语义验收。
- `10`：参数、仓库或任务输入无效。
- `11`：Codex CLI 不可用。
- `12`：Codex 登录不可用。
- `13`：本项目的混合模型开关处于关闭状态。
- `20`：Luna CLI 进程失败。
- `21`：缺少最终消息。
- `30`：检测到工作区范围违规。
- `40`：Wrapper 内部故障。
