extends SceneTree

# 单 suite 流式运行器：通过环境变量 GW_SUITE=res://... 指定要跑的 suite。
# （Godot headless 会丢弃 `--` 之后的参数，故用环境变量而非 --suite= 传参。）
# 每跑完立即 printerr 落盘，避免慢 suite 堵住看不到前期结果。

func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var suite_path := OS.get_environment("GW_SUITE")
	if suite_path == "":
		printerr("RESULT ERROR GW_SUITE env not set")
		quit(2)
		return
	var script: Script = load(suite_path)
	if script == null:
		printerr("RESULT ERROR failed to load %s" % suite_path)
		quit(2)
		return
	var suite: RefCounted = script.new()
	if not suite.has_method("run"):
		printerr("RESULT ERROR %s has no run()" % suite_path)
		quit(2)
		return
	var failures: Array = suite.run()
	if failures.is_empty():
		printerr("RESULT PASS %s" % suite_path)
	else:
		printerr("RESULT FAIL %s count=%d" % [suite_path, failures.size()])
		for f in failures:
			printerr("  - %s" % str(f))
	quit(0)
