extends SceneTree

const SUITES: Array[Script] = [
	preload("res://tests/unit/test_m23_strategy_planning.gd"),
	preload("res://tests/unit/test_m24_job_state_machine.gd"),
	preload("res://tests/unit/test_m25_livelihood_jobs.gd"),
]


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var failures: Array[String] = []
	for suite_script: Script in SUITES:
		var suite: RefCounted = suite_script.new()
		var suite_failures: Array[String] = suite.run()
		for failure: String in suite_failures:
			failures.append("%s: %s" % [suite_script.resource_path.get_file(), failure])
	if failures.is_empty():
		print("RELATED_SUITES_PASS")
		quit(0)
	else:
		for failure: String in failures:
			push_error(failure)
		print("RELATED_SUITES_FAIL failures=%d" % failures.size())
		quit(1)
