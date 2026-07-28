extends SceneTree

const TEST_SUITES: Array[Script] = [
	preload("res://tests/unit/test_project_bootstrap.gd"),
	preload("res://tests/unit/test_calendar_service.gd"),
	preload("res://tests/unit/test_config_service.gd"),
	preload("res://tests/unit/test_identity_and_random.gd"),
	preload("res://tests/unit/test_command_event_and_hash.gd"),
	preload("res://tests/unit/test_m1_state_collections.gd"),
	preload("res://tests/unit/test_world_bootstrap_service.gd"),
	preload("res://tests/unit/test_simulation_orchestrator.gd"),
	preload("res://tests/unit/test_simulation_run_controller.gd"),
	preload("res://tests/unit/test_query_snapshots.gd"),
	preload("res://tests/unit/test_m2_character_decision_state.gd"),
	preload("res://tests/unit/test_m2_issue_and_planning_depth.gd"),
	preload("res://tests/unit/test_m23_strategy_planning.gd"),
	preload("res://tests/unit/test_m24_job_state_machine.gd"),
	preload("res://tests/unit/test_m25_livelihood_jobs.gd"),
	preload("res://tests/unit/test_m26_wilderness_challenges.gd"),
	preload("res://tests/unit/test_m27_explanation_and_acceptance.gd"),
	preload("res://tests/unit/test_m28_save_load.gd"),
	preload("res://tests/unit/test_observation_information_windows.gd"),
	preload("res://tests/unit/test_m1_workbench_scene.gd"),
	preload("res://tests/unit/test_m1_long_regression.gd"),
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
