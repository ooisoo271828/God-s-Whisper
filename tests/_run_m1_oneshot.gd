extends SceneTree

## 跨进程确定性回归的单进程包装（2026-08-07 起替代同进程双跑）：
## Godot StringName 全局表跨 session 共享，同进程第二个 session 会被第一个污染（同 seed 分叉），
## 而独立进程各自干净表、完全确定。故 slow/instant 一致性改为两次独立进程对比：
##   godot --headless --path . --script res://tests/_run_m1_oneshot.gd -- --speed=slow
##   godot --headless --path . --script res://tests/_run_m1_oneshot.gd -- --speed=instant
## 两次输出的 M1_LONG_REGRESSION hash 应一致（由 tools/run_m1_determinism.cmd 对比）。

const SUITE := preload("res://tests/unit/test_m1_long_regression.gd")


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var speed: StringName = &"slow"
	for arg: String in args:
		if arg.begins_with("--speed="):
			speed = StringName(arg.get_slice("=", 1))
	var suite: RefCounted = SUITE.new()
	var failures: Array[String] = suite.run(speed)
	print("M1_ONESHOOT speed=%s failures=%d" % [String(speed), failures.size()])
	for f: String in failures:
		print("  FAIL: %s" % f)
	quit(0 if failures.is_empty() else 1)
