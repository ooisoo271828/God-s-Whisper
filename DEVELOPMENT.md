# 开发环境与启动

## 锁定环境

- Godot：`4.7.1-stable` 标准版；
- 语言：强类型 GDScript；
- 首验平台：Windows x86-64；
- 当前本机引擎：`D:\Godot\Godot_v4.7.1-stable_win64.exe`。

本机路径只用于开发命令，不进入运行规则、配置哈希或存档。

## 编辑器启动

在项目根目录运行：

```powershell
& "D:\Godot\Godot_v4.7.1-stable_win64.exe" --editor --path .
```

## 运行主场景

```powershell
& "D:\Godot\Godot_v4.7.1-stable_win64.exe" --path .
```

## 无界面测试

```powershell
& .\tools\run_tests.cmd
```

脚本等待 Godot 子进程结束并透传真实退出码；详细输出同时写入并回显 `.godot/test.log`。如 Godot 安装在其他位置，可把可执行文件绝对路径作为第一个参数传入。

## 当前边界

当前工程已建立正式应用入口、最小 `WorldState`、`SimulationSession`、只读查询快照、`SimClock`、真实六十年农历循环、配置清单和严格数据校验、稳定静态/运行 ID、PCG32 v1 和九个具名随机流，并已接入首条 `Command → Validation → Apply → DomainEvent → Query` 链路、同刻五段稳定排序与 `state-hash-v1`。最低调试窗口可查看项目/规则/数据版本、真实时间、事件数和权威哈希，并可按种子初始化、同种子重置、通过正式命令链测试推进一日。当前命令仅覆盖 M0 时间推进；人物、Job、场景和黑盒野外战斗仍按 M1—M2 顺序实施。
