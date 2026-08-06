extends SceneTree

const TEST_SUITES: Array[Script] = [
	preload("res://tests/unit/test_config_service.gd"),
	preload("res://tests/unit/test_world_bootstrap_service.gd"),
	preload("res://tests/unit/test_project_bootstrap.gd"),
]


func _init() -> void:
	call_deferred("_run_batch2b_tests")


func _run_batch2b_tests() -> void:
	var failures: Array[String] = []
	for suite_script: Script in TEST_SUITES:
		var suite: RefCounted = suite_script.new()
		for failure: String in suite.run():
			failures.append("%s: %s" % [suite_script.resource_path, failure])
	if failures.is_empty():
		print("PASS: Batch 2B config and bootstrap suites.")
		quit(0)
		return
	for failure: String in failures:
		push_error(failure)
	print("FAIL: %d failure(s)." % failures.size())
	quit(1)
