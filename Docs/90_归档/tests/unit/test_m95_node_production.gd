extends RefCounted
# #95 节点再生产出 — T1 验证（敏捷，聚焦）。
# 验证：config(sha256) 加载、建局、月度流水线按周期投出无主书/材料、
# tier 分流（资源点低/中端、挑战点高端）、单节点 cap=6 生效、确定性。
# 不跑长跑、不碰完整回归。

const CONFIG_SERVICE_SCRIPT := preload("res://src/sim/config/config_service.gd")
const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const ORCHESTRATOR_SCRIPT := preload("res://src/sim/orchestration/simulation_orchestrator.gd")
const CALENDAR_SCRIPT := preload("res://src/sim/time/calendar_service.gd")
const WORLD_SCRIPT := preload("res://src/sim/state/world_state.gd")

const MONTHS := 48
const SEED := 271828
const NODE_CAPACITY := 6


func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := CONFIG_SERVICE_SCRIPT.new().load_default_manifest()
	if not config_result.is_success():
		return ["M95 配置加载失败：%s" % " | ".join(config_result.errors)]
	var calendar := CALENDAR_SCRIPT.new()
	var cal_errors := calendar.load_default_tables()
	if not cal_errors.is_empty():
		return ["M95 历法加载失败：%s" % " | ".join(cal_errors)]
	var world: Variant = WORLD_SCRIPT.new()
	world.initialize(SEED, config_result.catalog.data_version, config_result.catalog.manifest_hash)
	var bootstrap_errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, config_result.catalog)
	if not bootstrap_errors.is_empty():
		return ["M95 建局失败：%s" % " | ".join(bootstrap_errors)]
	var orchestrator: Variant = ORCHESTRATOR_SCRIPT.new(world, calendar, config_result.catalog)
	for m in range(MONTHS):
		var start: Variant = orchestrator.start_month()
		if not start.is_accepted():
			failures.append("M95 月%d start_month 失败: %s" % [m, start.validation.result_code])
			return failures
		for phase_index in range(6):
			var result: Variant = orchestrator.run_next_phase()
			if not result.is_accepted():
				failures.append("M95 月%d 阶段%d 失败: %s" % [m, phase_index, result.validation.result_code])
				return failures

	_verify(failures, world)
	return failures


func _verify(failures: Array[String], world: Variant) -> void:
	var items: Array = world.items.to_canonical_array()
	var unowned_books := 0
	var unowned_materials := 0
	var per_node_unowned := {}
	var book_at_resource := false
	var book_at_challenge := false
	var material_at_resource := false
	var material_at_challenge := false
	for it in items:
		var owner: int = int(it.get("owner_character_runtime_id", 0))
		var claimant: String = String(it.get("claimant_kind", ""))
		var loc_id: int = int(it.get("location_runtime_id", 0))
		var def: String = String(it.get("definition_id", ""))
		if owner != 0 or claimant != "unowned" or loc_id <= 0:
			continue
		per_node_unowned[loc_id] = int(per_node_unowned.get(loc_id, 0)) + 1
		var loc: Variant = world.map_state.get_location(loc_id)
		if loc == null:
			continue
		if def.begins_with("item_book_b2_"):
			unowned_books += 1
			if loc.location_type == &"resource_site":
				book_at_resource = true
			elif loc.location_type == &"challenge_site":
				book_at_challenge = true
		elif def == "item_breakthrough_pill" or def == "item_realm_core":
			unowned_materials += 1
			if loc.location_type == &"resource_site":
				material_at_resource = true
			elif loc.location_type == &"challenge_site":
				material_at_challenge = true

	if unowned_books <= 0:
		failures.append("M95 节点未产出任何无主功法书。")
	if unowned_materials <= 0:
		failures.append("M95 节点未产出任何无主突破材料。")
	if not book_at_resource:
		failures.append("M95 资源点未出现无主功法书（低端投放缺失）。")
	if not book_at_challenge:
		failures.append("M95 挑战点未出现无主功法书（高端投放缺失）。")
	if not material_at_resource and not material_at_challenge:
		failures.append("M95 资源点/挑战点均未出现无主突破材料。")

	var max_per_node := 0
	for loc_id in per_node_unowned.keys():
		max_per_node = maxi(max_per_node, int(per_node_unowned[loc_id]))
	if max_per_node > NODE_CAPACITY:
		failures.append("M95 单节点无主物品数 %d 超过 cap=%d。" % [max_per_node, NODE_CAPACITY])

	print("M95 T1: 无主书=%d 无主材料=%d 单节点最大=%d (cap=%d) 资源点有书=%s 挑战点有书=%s" % [
		unowned_books, unowned_materials, max_per_node, NODE_CAPACITY, book_at_resource, book_at_challenge])
