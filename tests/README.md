# 测试目录

测试分为：

- `unit/`：纯规则和数据结构测试；
- `scenarios/`：固定种子场景集成测试；
- `regression/`：状态哈希、存档和长时间回归。

当前测试入口覆盖 M0—M2 全部既有契约、M3.1—M3.6 任务规则链、M3.7 因果下钻与跳转、M3.8 A—H 目录/任务中途存档等价、M3.9 模拟健康门槛、观察窗、工作台和 10 年长期回归，共 30 个测试套件。

从项目根目录运行：

```powershell
& .\tools\run_tests.cmd
```

只运行 M2 的 A—H 固定验收场景：

```powershell
& .\tools\run_m2_acceptance.cmd
```

只运行 M3 的 A—H 固定验收场景：

```powershell
& .\tools\run_m3_acceptance.cmd
```

运行固定种子 24/60/120 个月模拟健康审计：

```powershell
& .\tools\run_health_audit.cmd
```

健康审计同时输出 Markdown 和 JSON；任一窗口出现硬失败时命令返回非零退出码。

不要用 Windows PowerShell 的直接 GUI 进程启动结果判断测试成败；统一 `.cmd` 脚本会等待 Godot 并透传子进程退出码，也不受 PowerShell 脚本执行策略限制。
