extends SceneTree

const SUITE := preload("res://tests/unit/test_m28_save_load.gd")


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var failures: Array[String] = SUITE.new().run()
	if failures.is_empty():
		print("PASS: M2.8 save/load suite.")
		quit(0)
		return
	for failure: String in failures:
		push_error(failure)
	print("FAIL: %d M2.8 failure(s)." % failures.size())
	quit(1)
