# 测试目录

测试分为：

- `unit/`：纯规则和数据结构测试；
- `scenarios/`：固定种子场景集成测试；
- `regression/`：状态哈希、存档和长时间回归。

当前测试入口包含工程启动、真实农历、配置清单、稳定 ID、确定性随机、命令与领域事件、稳定排序和状态哈希，共五个测试套件。

从项目根目录运行：

```powershell
& .\tools\run_tests.cmd
```

不要用 Windows PowerShell 的直接 GUI 进程启动结果判断测试成败；统一 `.cmd` 脚本会等待 Godot 并透传子进程退出码，也不受 PowerShell 脚本执行策略限制。
