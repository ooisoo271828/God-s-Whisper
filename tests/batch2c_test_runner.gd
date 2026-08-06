extends SceneTree

const TEST_SUITES: Array[Script] = [
	preload("res://tests/unit/test_batch2c_book_availability.gd"),
	preload("res://tests/unit/test_m23_strategy_planning.gd"),
	preload("res://tests/unit/test_m45_technique_jobs.gd"),
	preload("res://tests/unit/test_m49_population_recruitment.gd"),
]


func _init() -> void:
	call_deferred("_run_batch2c_tests")


func _run_batch2c_tests() -> void:
	var failures: Array[String] = []
	for suite_script: Script in TEST_SUITES:
		var suite: RefCounted = suite_script.new()
		for failure: String in suite.run():
			failures.append("%s: %s" % [suite_script.resource_path, failure])
	if failures.is_empty():
		print("PASS: Batch 2C entity technique-book availability suites.")
		quit(0)
		return
	for failure: String in failures:
		push_error(failure)
	print("FAIL: %d Batch 2C failure(s)." % failures.size())
	quit(1)
