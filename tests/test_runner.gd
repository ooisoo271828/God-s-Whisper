extends SceneTree

const TEST_SUITES: Array[Script] = [
	preload("res://tests/unit/test_project_bootstrap.gd"),
	preload("res://tests/unit/test_calendar_service.gd"),
	preload("res://tests/unit/test_config_service.gd"),
	preload("res://tests/unit/test_identity_and_random.gd"),
	preload("res://tests/unit/test_command_event_and_hash.gd"),
]


func _init() -> void:
	call_deferred("_run_all_tests")


func _run_all_tests() -> void:
	var all_failures: Array[String] = []
	var suite_count: int = 0

	for suite_script: Script in TEST_SUITES:
		suite_count += 1
		var suite: RefCounted = suite_script.new()
		var suite_failures: Array[String] = suite.run()
		for failure: String in suite_failures:
			all_failures.append("%s: %s" % [suite_script.resource_path, failure])

	if all_failures.is_empty():
		print("PASS: %d test suite(s)." % suite_count)
		quit(0)
		return

	for failure: String in all_failures:
		push_error(failure)
	print("FAIL: %d failure(s) across %d suite(s)." % [all_failures.size(), suite_count])
	quit(1)
