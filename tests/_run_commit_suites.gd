extends SceneTree

const SUITES: Array[Script] = [
	preload("res://tests/unit/test_m28_save_load.gd"),
	preload("res://tests/unit/test_m51_combat.gd"),
	preload("res://tests/unit/test_m35_task_response_and_pickup.gd"),
	preload("res://tests/unit/test_m36_task_delivery_and_evaluation.gd"),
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
		print("COMMIT_SUITES_PASS")
		quit(0)
	else:
		for failure: String in failures:
			print("FAILURE| " + failure)
		print("COMMIT_SUITES_FAIL failures=%d" % failures.size())
		quit(1)
