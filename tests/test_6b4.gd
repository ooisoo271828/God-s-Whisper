extends SceneTree

const TEST_SUITES: Array[Script] = [
	preload("res://tests/unit/test_spatial_movement.gd"),
	preload("res://tests/unit/test_spatial_movement_repair.gd"),
]

func _init() -> void:
	call_deferred("_run_all_tests")

func _run_all_tests() -> void:
	var all_failures: Array[String] = []
	for suite_script: Script in TEST_SUITES:
		var suite: RefCounted = suite_script.new()
		var suite_failures: Array[String] = suite.run()
		if not suite_failures.is_empty():
			all_failures.append_array(suite_failures)
			print("FAIL: %s (%d)" % [suite_script.resource_path, suite_failures.size()])
			for f: String in suite_failures:
				print("  - " + f)
		else:
			print("PASS: %s" % suite_script.resource_path)
	if all_failures.is_empty():
		print("6B4_OK")
		quit(0)
	else:
		print("6B4_FAIL (%d)" % all_failures.size())
		quit(1)
