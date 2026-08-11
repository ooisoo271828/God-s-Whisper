extends RefCounted

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const SAVE_SERVICE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")
const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const SAVE_PATH: String = "user://m28_roundtrip_test.gwsave"
const REGRESSION_SEED: int = 271828
const PHASES_PER_MONTH: int = 6


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_mid_month_file_roundtrip(failures)
	_test_corrupt_and_incompatible_envelopes_rejected(failures)
	# 注：原 5+5=10 长期存读档等价（_test_five_plus_five_equals_continuous_ten）已移出本套件——
	# 它需在同进程内开 3 个模拟会话，踩 Godot StringName 全局表 + 静态状态跨会话污染，
	# 每次全量 T2 假失败（full_regression.log 既存）。正法 = 3 独立进程对比，
	# 由 tools/run_m28_determinism.py 编排（tests/_run_m28_oneshot.gd 三模式）。
	# 存读档等价性的短窗覆盖由本套件尺子1（月中往返）+ m38/m34 承担，无覆盖空洞。
	_cleanup_save_file()
	return failures


func _test_mid_month_file_roundtrip(failures: Array[String]) -> void:
	var source := SimulationSession.new()
	var errors: Array[String] = source.initialize(2801)
	if not errors.is_empty():
		failures.append("M2.8月中往返初始化失败：%s" % " | ".join(errors))
		return
	var controller := RUN_CONTROLLER_SCRIPT.new(source)
	var results: Array[CommandExecutionResult] = controller.step_one_phase()
	_expect_true(failures, not results.is_empty() and results[-1].is_accepted(), "月中存档样本应完成首个模拟阶段。")
	var expected_hash: String = source.calculate_state_hash()
	var expected_flow: Dictionary = source.get_flow_control_state().duplicate(true)
	errors = source.save_game(SAVE_PATH)
	_expect_true(failures, errors.is_empty(), "版本化存档应能写入用户路径：%s" % " | ".join(errors))
	var restored := SimulationSession.new()
	errors = restored.load_game(SAVE_PATH)
	_expect_true(failures, errors.is_empty(), "新会话应能读取月中存档：%s" % " | ".join(errors))
	if errors.is_empty():
		_expect_equal(failures, restored.calculate_state_hash(), expected_hash, "月中读档必须恢复完全相同的权威哈希。")
		_expect_equal(failures, restored.get_flow_control_state(), expected_flow, "月中读档必须恢复同一月份、阶段和流程状态。")
		_expect_equal(failures, restored.get_character_summaries().size(), 40, "读档后人物集合索引应完整重建。")
		_expect_equal(failures, restored.get_map_overview().location_count, 179, "读档后地图地点索引应完整重建（含 P3-B 新增 64 酒馆）。")
		var organizations: Array[RefCounted] = restored.get_organization_summaries()
		_expect_equal(failures, organizations.size(), 4, "读档后宗门集合索引应完整重建。")
		var organization_detail: RefCounted = restored.get_organization_detail(organizations[0].runtime_id)
		_expect_equal(failures, organization_detail.positions.size(), 1, "读档后宗门任职应恢复为强类型状态。")
		_expect_equal(failures, organization_detail.reports.size(), 1, "读档后有效职位报告应恢复并可查询。")


func _test_corrupt_and_incompatible_envelopes_rejected(failures: Array[String]) -> void:
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		failures.append("M2.8坏档测试配置加载失败。")
		return
	var catalog: ConfigCatalog = config_result.catalog
	var session := SimulationSession.new()
	var init_errors: Array[String] = session.initialize(2802)
	if not init_errors.is_empty():
		failures.append("M2.8坏档测试会话初始化失败。")
		return
	var world_result := _world_for_seed(catalog, 2802)
	if world_result["world_state"] == null:
		failures.append_array(world_result["errors"])
		return
	var service := SAVE_SERVICE_SCRIPT.new()
	var envelope: Dictionary = service.create_envelope(world_result["world_state"], catalog)
	var corrupt: Dictionary = envelope.duplicate(true)
	corrupt["payload"]["sim_tick"] = 12345
	_expect_rejected(failures, service.restore_from_envelope(corrupt, catalog), "被篡改但未重签的payload必须被拒绝。")
	var wrong_schema: Dictionary = envelope.duplicate(true)
	wrong_schema["save_schema_version"] = 999
	_expect_rejected(failures, service.restore_from_envelope(wrong_schema, catalog), "未知存档schema必须被明确拒绝。")
	var wrong_manifest: Dictionary = envelope.duplicate(true)
	wrong_manifest["data_manifest_hash"] = "not-current-manifest"
	_expect_rejected(failures, service.restore_from_envelope(wrong_manifest, catalog), "配置清单哈希不一致的存档必须被拒绝。")


func _world_for_seed(catalog: ConfigCatalog, seed: int) -> Dictionary:
	var world := WorldState.new()
	world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	var bootstrap: RefCounted = BOOTSTRAP_SCRIPT.new()
	var errors: Array[String] = bootstrap.bootstrap(world, catalog)
	return {"errors": errors, "world_state": world if errors.is_empty() else null}


func _expect_rejected(failures: Array[String], result: Dictionary, message: String) -> void:
	if result.get("errors", []).is_empty() or result.get("world_state") != null:
		failures.append(message)


func _cleanup_save_file() -> void:
	var absolute_path := ProjectSettings.globalize_path(SAVE_PATH)
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(absolute_path)


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
