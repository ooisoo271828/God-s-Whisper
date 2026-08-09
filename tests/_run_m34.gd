extends SceneTree

const SUITE := preload("res://tests/unit/test_m34_organization_tasks.gd")


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var failures: Array[String] = SUITE.new().run()
	for f: String in failures:
		print("M34_FAIL| " + f)
	print("M34_DONE failures=%d" % failures.size())
	quit(0)
