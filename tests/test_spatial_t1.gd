extends SceneTree

const TEST_SUITES: Array[Script] = [
	preload("res://tests/unit/test_spatial_grid_service.gd"),
]


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var all_failures: Array[String] = []
	for suite_script: Script in TEST_SUITES:
		var suite: RefCounted = suite_script.new()
		for failure: String in suite.run():
			all_failures.append("%s: %s" % [suite_script.resource_path, failure])
	if all_failures.is_empty():
		print("PASS: spatial T1 (%d suite)." % TEST_SUITES.size())
		quit(0)
		return
	for failure: String in all_failures:
		push_error(failure)
	print("FAIL: %d failure(s)." % all_failures.size())
	quit(1)
