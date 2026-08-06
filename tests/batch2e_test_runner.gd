extends SceneTree

const TEST_SUITES: Array[Script] = [
	preload("res://tests/unit/test_batch2e_planning_visibility.gd"),
	preload("res://tests/unit/test_batch2c_book_availability.gd"),
	preload("res://tests/unit/test_batch2d_realm_technique_gate.gd"),
	preload("res://tests/unit/test_m45_technique_jobs.gd"),
	preload("res://tests/unit/test_m1_workbench_scene.gd"),
]


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var failures: Array[String] = []
	for suite_script: Script in TEST_SUITES:
		for failure: String in suite_script.new().run():
			failures.append("%s: %s" % [suite_script.resource_path, failure])
	if failures.is_empty():
		print("PASS: Batch 2E current-stage planning and visibility suites.")
		quit(0)
		return
	for failure: String in failures:
		push_error(failure)
	print("FAIL: %d Batch 2E failure(s)." % failures.size())
	quit(1)
