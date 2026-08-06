extends RefCounted

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const COMBAT_SEED: int = 42


func run() -> Array[String]:
	var failures: Array[String] = []
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(COMBAT_SEED)
	if not errors.is_empty():
		return ["战斗测试初始化失败：%s" % " | ".join(errors)]
	
	# Verify combat attributes exist on vital state
	var has_vital_fields := false
	for summary: RefCounted in session.get_character_summaries():
		var detail: Variant = session.get_character_detail(summary.runtime_id)
		if detail != null:
			has_vital_fields = true
			break
	_expect_true(failures, has_vital_fields, "人物详情快照应可加载。")
	
	# Run 24 months with combat enabled
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	controller.set_display_speed(&"instant")
	controller.run_continuously()
	for _phase in range(24 * 6):
		if not controller.update(0.0):
			break
	controller.pause()
	
	# Verify world health
	var report: Dictionary = session.get_simulation_health_report(24)
	var metrics: Dictionary = report.get("metrics", {})
	_expect_true(failures, metrics.has("population_count"), "健康审计应包含人口指标。")
	_expect_equal(failures, metrics.get("resource_negative_count", -1), 0, "战斗运行不得产生负资源。")
	
	var world_hash := session.calculate_state_hash()
	print("M5_COMBAT_TEST seed=%d months=24 hash=%s population=%d" % [
		COMBAT_SEED, world_hash, int(metrics.get("population_count", 0))
	])
	
	# Verify save/load equivalence
	var quick_path := "user://m5_combat_test.gwsave"
	var save_errors: Array[String] = session.save_game(quick_path)
	if not save_errors.is_empty():
		failures.append("战斗世界存档失败：%s" % " | ".join(save_errors))
		return failures
	
	var loaded := SimulationSession.new()
	var load_errors: Array[String] = loaded.load_game(quick_path)
	if not load_errors.is_empty():
		failures.append("战斗世界读档失败：%s" % " | ".join(load_errors))
		return failures
	
	_expect_equal(failures, loaded.calculate_state_hash(), world_hash, "战斗世界读档后权威哈希必须一致。")

	var session_world: WorldState = session.get_world_state_reference()
	var loaded_world: WorldState = loaded.get_world_state_reference()
	_expect_true(failures, session_world.combat_service.to_canonical_array().size() > 0, "生命周期回归样本必须实际包含战斗实例。")
	var session_world_weak: WeakRef = weakref(session_world)
	var loaded_world_weak: WeakRef = weakref(loaded_world)
	session_world = null
	loaded_world = null
	controller = null
	session = null
	loaded = null
	_expect_true(failures, session_world_weak.get_ref() == null, "结束战斗不得通过 CombatInstance 强引用泄漏原世界。")
	_expect_true(failures, loaded_world_weak.get_ref() == null, "读档恢复的战斗实例不得强引用泄漏世界。")
	if FileAccess.file_exists(quick_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(quick_path))
	
	return failures


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
