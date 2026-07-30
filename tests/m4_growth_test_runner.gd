extends SceneTree

const SUITES: Array[Script] = [
	preload("res://tests/unit/test_m45_technique_jobs.gd"),
	preload("res://tests/unit/test_m46_substage_breakthrough.gd"),
	preload("res://tests/unit/test_m47_realm_breakthrough.gd"),
	preload("res://tests/unit/test_m48_lifespan_and_death.gd"),
	preload("res://tests/unit/test_m49_population_recruitment.gd"),
]


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var failures: Array[String] = []
	for suite: Script in SUITES:
		for failure: String in suite.new().run():
			failures.append("%s: %s" % [suite.resource_path, failure])
	if failures.is_empty():
		print("PASS: M4.5-M4.9 growth and population suites.")
		quit(0)
		return
	for failure: String in failures: push_error(failure)
	print("FAIL: %d M4.5-M4.9 failure(s)." % failures.size())
	quit(1)
