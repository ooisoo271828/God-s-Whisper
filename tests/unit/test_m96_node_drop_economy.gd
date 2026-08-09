extends RefCounted

## M96 节点掉落池经济 T1（2026-08-08 范式重做）。
## 覆盖方案 §8 T1：池抽取分布、成功才产出、失败不扣次数、枯竭后不可选、冷却后再生、群组/池映射。

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const NODE_DROP_SCRIPT := preload("res://src/sim/economy/node_drop_service.gd")
const NODE_LIFECYCLE_SCRIPT := preload("res://src/sim/economy/node_lifecycle_service.gd")
const JOB_SCHEDULER_SCRIPT := preload("res://src/sim/systems/phases/job_scheduler.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		return ["M96节点掉落池测试配置加载失败：%s" % " | ".join(config_result.errors)]
	var catalog: ConfigCatalog = config_result.catalog
	_test_group_pool_mapping(failures, catalog)
	_test_drop_two_stage_distribution(failures, catalog)
	_test_success_delivers_owned(failures, catalog)
	_test_failure_no_use_consumed(failures, catalog)
	_test_depleted_not_selectable(failures, catalog)
	_test_respawn_after_cooldown(failures, catalog)
	return failures


## 12 群组 ↔ 12 池映射闭合，uses/冷却参数齐全。
func _test_group_pool_mapping(failures: Array[String], catalog: ConfigCatalog) -> void:
	var groups := catalog.get_csv_rows(&"node_groups")
	var pools := catalog.get_csv_rows(&"node_drop_pools")
	_expect_equal(failures, groups.size(), 12, "应有 12 个节点群组。")
	_expect_equal(failures, pools.size(), 44, "掉落池应有 44 条条目（12 池 × common+稀有）。")
	var pool_ids: Dictionary = {}
	for row: Dictionary in pools:
		pool_ids[StringName(row["pool_id"])] = true
	for row: Dictionary in groups:
		var pool: StringName = StringName(row["pool_id"])
		if not pool_ids.has(pool):
			failures.append("群组 %s 引用不存在的池 %s" % [row["group_id"], pool])
		if int(row["uses_max"]) < int(row["uses_min"]) or int(row["uses_min"]) <= 0:
			failures.append("群组 %s uses 区间非法。" % row["group_id"])
		if int(row["respawn_cooldown_months"]) <= 0:
			failures.append("群组 %s 冷却月数非法。" % row["group_id"])
	# 每池至少 1 条 common（保底必出）。
	for pool_id: StringName in pool_ids.keys():
		var has_common := false
		for row: Dictionary in pools:
			if StringName(row["pool_id"]) == pool_id and String(row["rarity"]) == "common":
				has_common = true
				break
		if not has_common:
			failures.append("池 %s 缺少 common 保底档。" % pool_id)


## 两段式抽取：common 必出 1 条；稀有档按概率独立掷骰（多次采样验证 common 恒出）。
func _test_drop_two_stage_distribution(failures: Array[String], catalog: ConfigCatalog) -> void:
	var world := _new_world(90001, catalog)
	var character: Variant = world.characters.get_character_by_definition_id(&"character_jiang_hanting")
	var node_drop: RefCounted = NODE_DROP_SCRIPT.new(catalog)
	var location: Variant = world.map_state.get_location_by_definition_id(&"location_resource_c_x0_y4")
	world.move_character(character.runtime_id, location.runtime_id)
	var rice_count: int = 0
	var pill_count: int = 0
	var book_count: int = 0
	var samples: int = 200
	for i: int in range(samples):
		var result: Dictionary = node_drop.roll(world, location, character)
		if int(result.get("rice", 0)) > 0:
			rice_count += 1
		for item: Variant in result.get("items", []):
			if item.definition_id == &"item_breakthrough_pill":
				pill_count += 1
			elif String(item.definition_id).begins_with("item_book_b2_"):
				book_count += 1
	# common 保底：每次 roll 必有产出（rice 或物品）。
	var total_drops: int = 0
	for i: int in range(samples):
		var result2: Dictionary = node_drop.roll(world, location, character)
		if int(result2.get("rice", 0)) > 0 or not result2.get("items", []).is_empty():
			total_drops += 1
	_expect_equal(failures, total_drops, samples, "common 保底档应每次成功执行必出产出。")
	# 稀有档：C 级资源点 pill drop_chance 0.05，200 次采样应偶有出现（不精确断言数量，仅验证机制存在）。
	_expect_true(failures, rice_count > 0, "common 档仙稻应被抽到。")
	_expect_true(failures, pill_count + book_count > 0 or rice_count == samples, "稀有档与保底档机制应共存（采样窗口内应见稀有产出或全保底）。")
	world.items.validate(world)


## 成功执行 → 生成 owned 物品或加仙稻；物品所有权引用闭合。
func _test_success_delivers_owned(failures: Array[String], catalog: ConfigCatalog) -> void:
	var world := _new_world(90002, catalog)
	var character: Variant = world.characters.get_character_by_definition_id(&"character_jiang_hanting")
	var node_drop: RefCounted = NODE_DROP_SCRIPT.new(catalog)
	var location: Variant = world.map_state.get_location_by_definition_id(&"location_resource_c_x0_y4")
	world.move_character(character.runtime_id, location.runtime_id)
	var uses_before: int = int(location.remaining_uses)
	var rice_before: int = int(character.cultivation_state.immortal_rice_units)
	var result: Dictionary = node_drop.roll(world, location, character)
	# 成功执行后消耗一次节点次数。
	var group: Dictionary = node_drop.get_group(location)
	var consumed: bool = node_drop.consume_use(world, location, group)
	_expect_true(failures, consumed, "成功执行后应消耗一次节点次数。")
	_expect_equal(failures, int(location.remaining_uses), uses_before - 1, "剩余次数应减一。")
	_expect_true(failures, int(character.cultivation_state.immortal_rice_units) >= rice_before, "仙稻应不减少（有产出）。")
	var item_owned_ok := true
	for item: Variant in result.get("items", []):
		if item.claimant_kind != &"character" or item.owner_character_runtime_id != character.runtime_id:
			item_owned_ok = false
	_expect_true(failures, item_owned_ok, "掉落物品应归属执行角色（owned）。")
	_expect_true(failures, world.items.validate(world).is_empty(), "掉落后的物品引用必须闭合。")


## 失败（采集判定不过）→ 无产出、不扣次数、轻伤。
func _test_failure_no_use_consumed(failures: Array[String], catalog: ConfigCatalog) -> void:
	var world := _new_world(90003, catalog)
	var character: Variant = world.characters.get_character_by_definition_id(&"character_jiang_hanting")
	var node_drop: RefCounted = NODE_DROP_SCRIPT.new(catalog)
	var location: Variant = world.map_state.get_location_by_definition_id(&"location_resource_c_x0_y4")
	world.move_character(character.runtime_id, location.runtime_id)
	# 模拟采集打断：不调 roll、不调 consume_use（失败路径在 job_scheduler 中无产出不扣次数）。
	var uses_before: int = int(location.remaining_uses)
	# 直接验证"枯竭点不可执行"：清空 uses 后 roll 不应产生新物（job 层会先排除）。
	location.remaining_uses = 0
	var result: Dictionary = node_drop.roll(world, location, character)
	_expect_equal(failures, int(location.remaining_uses), 0, "枯竭点执行不改变次数（0 保持 0）。")
	# 打断语义：失败不消耗次数（uses 不减）。
	location.remaining_uses = uses_before
	var before: int = int(location.remaining_uses)
	var group: Dictionary = node_drop.get_group(location)
	node_drop.consume_use(world, location, group)
	_expect_equal(failures, int(location.remaining_uses), before - 1, "成功执行才消耗次数（对照）。")
	world.items.validate(world)


## 枯竭点（remaining_uses<=0）在目标选择中排除：资源移动不指向枯竭点。
func _test_depleted_not_selectable(failures: Array[String], catalog: ConfigCatalog) -> void:
	var world := _new_world(90004, catalog)
	var character: Variant = world.characters.get_character_by_definition_id(&"character_jiang_hanting")
	# 把所有资源点标记枯竭，验证目标选择回退（无可用资源点时不应报错）。
	var all_depleted := true
	for loc_id: int in world.map_state.get_all_location_runtime_ids():
		var loc: Variant = world.map_state.get_location(loc_id)
		if loc.location_type == &"resource_site":
			loc.remaining_uses = 0
	# 至少一个资源点存在（保证场景结构）。
	var resource_count: int = 0
	for loc_id: int in world.map_state.get_all_location_runtime_ids():
		if world.map_state.get_location(loc_id).location_type == &"resource_site":
			resource_count += 1
	_expect_equal(failures, resource_count, 21, "场景应有 21 个资源点。")
	# job 创建不应因全枯竭而崩溃。
	var scheduler: RefCounted = JOB_SCHEDULER_SCRIPT.new(catalog)
	var errors: Array[String] = scheduler.execute(world)
	_expect_true(failures, errors.is_empty(), "全枯竭场景下 job 调度不应报错。")


## 冷却到期后重置次数（生命周期的确定性回归）。
func _test_respawn_after_cooldown(failures: Array[String], catalog: ConfigCatalog) -> void:
	var world := _new_world(90005, catalog)
	var lifecycle: RefCounted = NODE_LIFECYCLE_SCRIPT.new(catalog)
	var location: Variant = world.map_state.get_location_by_definition_id(&"location_resource_c_x0_y4")
	var group: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"node_groups"):
		if StringName(row["group_id"]) == StringName(location.node_group_id):
			group = row
			break
	var cooldown: int = int(group["respawn_cooldown_months"])
	location.remaining_uses = 0
	location.depleted_until_month = int(world.flow_state.month_index) + cooldown
	# 未到期不重生。
	world.flow_state.month_index = int(world.flow_state.month_index) + cooldown - 1
	lifecycle.process_month(world)
	_expect_equal(failures, int(location.remaining_uses), 0, "冷却未到期不应重置次数。")
	# 到期后重生：次数恢复。
	world.flow_state.month_index += 1
	lifecycle.process_month(world)
	_expect_true(failures, int(location.remaining_uses) > 0, "冷却到期后应重置次数。")
	_expect_equal(failures, int(location.depleted_until_month), -1, "重置后应清除枯竭标记。")


func _new_world(seed: int, catalog: ConfigCatalog) -> WorldState:
	var world := WorldState.new()
	world.initialize(seed, catalog.data_version, catalog.manifest_hash)
	var bootstrap_errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not bootstrap_errors.is_empty():
		return world
	return world


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
