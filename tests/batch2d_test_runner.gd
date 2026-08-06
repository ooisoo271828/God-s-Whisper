extends SceneTree

const TEST_SUITES: Array[Script] = [
	preload("res://tests/unit/test_batch2d_realm_technique_gate.gd"),
	preload("res://tests/unit/test_m47_realm_breakthrough.gd"),
]


func _init() -> void:
	call_deferred("_run_batch2d_tests")


func _run_batch2d_tests() -> void:
	var failures: Array[String] = []
	for suite_script: Script in TEST_SUITES:
		for failure: String in suite_script.new().run():
			failures.append("%s: %s" % [suite_script.resource_path, failure])
	if failures.is_empty():
		print("PASS: Batch 2D current-stage technique gate suites.")
		quit(0)
		return
	for failure: String in failures:
		push_error(failure)
	print("FAIL: %d Batch 2D failure(s)." % failures.size())
	quit(1)
