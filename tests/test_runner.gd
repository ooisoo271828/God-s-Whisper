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
	preload("res://tests/unit/test_m31_organization_authority.gd"),
	preload("res://tests/unit/test_m32_organization_affairs.gd"),
	preload("res://tests/unit/test_m33_organization_decisions.gd"),
	preload("res://tests/unit/test_m34_organization_tasks.gd"),
	preload("res://tests/unit/test_m35_task_response_and_pickup.gd"),
	preload("res://tests/unit/test_m36_task_delivery_and_evaluation.gd"),
	preload("res://tests/unit/test_m37_organization_causal_drilldown.gd"),
	preload("res://tests/unit/test_m94_organization_lifecycle.gd"),
	preload("res://tests/unit/test_m38_acceptance_and_determinism.gd"),
	preload("res://tests/unit/test_m39_simulation_health_audit.gd"),
	preload("res://tests/unit/test_m41_material_contracts.gd"),
	preload("res://tests/unit/test_m42_territory_production.gd"),
	preload("res://tests/unit/test_m43_asset_trade.gd"),
	preload("res://tests/unit/test_m44_territory_expansion.gd"),
	preload("res://tests/unit/test_m45_technique_jobs.gd"),
	preload("res://tests/unit/test_m46_substage_breakthrough.gd"),
	preload("res://tests/unit/test_m47_realm_breakthrough.gd"),
	preload("res://tests/unit/test_m48_lifespan_and_death.gd"),
	preload("res://tests/unit/test_m49_population_recruitment.gd"),
	preload("res://tests/unit/test_m51_combat.gd"),
	preload("res://tests/unit/test_m53_rumor.gd"),
	preload("res://tests/unit/test_m96_node_drop_economy.gd"),
	preload("res://tests/unit/test_m54_57_integration.gd"),
	preload("res://tests/unit/test_observation_information_windows.gd"),
	preload("res://tests/unit/test_m1_workbench_scene.gd"),
	# 批次 6：40×40 亚格空间重构。
	preload("res://tests/unit/test_spatial_grid_service.gd"),
	preload("res://tests/unit/test_spatial_cache_and_query.gd"),
	preload("res://tests/unit/test_spatial_placement.gd"),
	preload("res://tests/unit/test_spatial_movement.gd"),
	preload("res://tests/unit/test_spatial_movement_repair.gd"),
	preload("res://tests/unit/test_spatial_behavior_legality.gd"),
	preload("res://tests/unit/test_spatial_save.gd"),
	preload("res://tests/unit/test_spatial_health_metrics.gd"),
	preload("res://tests/unit/test_m1_long_regression.gd"),
	# Pkg-0~3 评分内核重构验收（2026-08-10 施工）。
	preload("res://tests/unit/test_pkg0_scoring_kernel.gd"),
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
