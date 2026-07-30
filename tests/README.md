# 测试目录

测试分为：

- `unit/`：纯规则和数据结构测试；
- `scenarios/`：固定种子场景集成测试；
- `regression/`：状态哈希、存档和长时间回归。

当前测试入口覆盖 M0—M3 全部既有契约，以及 M4.1—M4.9 的物质状态、领地产出、资产交易、领地扩张、功法传承、大小阶段突破、寿元、统一死亡、遗产、五年补员与组织吸纳，共 39 个测试套件。

从项目根目录运行：

```powershell
& .\tools\run_tests.cmd
```

只运行 M4.5—M4.9 成长、死亡与人口专项套件：

```powershell
& .\tools\run_tests.cmd "E:\VibeCoding\Godot_v4.7.1-stable_win64.exe\Godot_v4.7.1-stable_win64_console.exe" "res://tests/m4_growth_test_runner.gd"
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
