extends RefCounted


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_runtime_ids(failures)
	_test_definition_ids(failures)
	_test_pcg32_golden_sequence(failures)
	_test_named_streams(failures)
	_test_session_integration(failures)
	return failures


func _test_runtime_ids(failures: Array[String]) -> void:
	var allocator := RuntimeIdAllocator.new()
	_expect_equal(failures, allocator.allocate(), 1, "首个运行ID应为1。")
	_expect_equal(failures, allocator.allocate(), 2, "运行ID应单调递增。")
	_expect_equal(failures, allocator.next_runtime_id, 3, "分配两个ID后下一ID应为3。")
	if allocator.restore_next_runtime_id(0):
		failures.append("0是无效ID，不得作为恢复后的下一ID。")
	if not allocator.restore_next_runtime_id(100):
		failures.append("应能从存档恢复合法的下一ID。")
	_expect_equal(failures, allocator.allocate(), 100, "恢复后应从指定ID继续分配。")
	allocator.restore_next_runtime_id(RuntimeIdAllocator.MAX_RUNTIME_ID)
	_expect_equal(failures, allocator.allocate(), RuntimeIdAllocator.MAX_RUNTIME_ID, "最大int64 ID应只能分配一次。")
	_expect_equal(failures, allocator.allocate(), RuntimeIdAllocator.INVALID_RUNTIME_ID, "ID空间耗尽后应返回无效ID。")


func _test_definition_ids(failures: Array[String]) -> void:
	var valid_ids: Array[String] = [
		"job_move_basic", "challenge_wild_beast_01", "item_beast_fang",
	]
	for definition_id: String in valid_ids:
		if not DefinitionIdValidator.is_valid(definition_id):
			failures.append("合法静态定义ID被拒绝：%s。" % definition_id)
	var invalid_ids: Array[String] = [
		"", "Job_Move", "1item", "item__fang", "_item", "item_", "item fang", "物品_牙",
	]
	for definition_id: String in invalid_ids:
		if DefinitionIdValidator.is_valid(definition_id):
			failures.append("非法静态定义ID未被拒绝：%s。" % definition_id)


func _test_pcg32_golden_sequence(failures: Array[String]) -> void:
	var random := Pcg32Random.new()
	random.seed(42, 54)
	var expected: Array[int] = [
		0xa15c02b7,
		0x7b47f409,
		0xba1d3330,
		0x83d2f293,
		0xbfa4784b,
		0xcbed606e,
	]
	for expected_value: int in expected:
		_expect_equal(failures, random.next_u32(), expected_value, "PCG32必须匹配官方黄金序列。")
	_expect_equal(failures, random.draw_count, expected.size(), "PCG32调用次数应可存档和诊断。")
	_expect_equal(failures, random.next_bounded(0), -1, "无效bound应被拒绝。")
	for index: int in range(200):
		var bounded := random.next_bounded(7)
		if bounded < 0 or bounded >= 7:
			failures.append("无偏范围随机结果必须位于[0, 7)。")
			break


func _test_named_streams(failures: Array[String]) -> void:
	var first := RandomStreamService.new()
	var second := RandomStreamService.new()
	first.initialize(271828)
	second.initialize(271828)
	_expect_equal(failures, first.get_stream_count(), 17, "M5.1必须创建17个固定具名流（含combat_initiation与node_drop）。")
	var named_stream_golden: Array[int] = [
		0xb420f50d,
		0x02af5fdd,
		0x862d7dce,
		0x9c4d6664,
		0x834620f5,
		0xcc0c68a1,
	]
	for expected_value: int in named_stream_golden:
		var first_value := first.next_u32(&"world_generation")
		_expect_equal(failures, first_value, expected_value, "根种子和流名派生序列必须匹配M0黄金值。")
		_expect_equal(
			failures,
			first_value,
			second.next_u32(&"world_generation"),
			"同一根种子和流名必须产生相同序列。"
		)

	var untouched_job_value := second.next_u32(&"job_resolution")
	for draw_index: int in range(100):
		first.next_u32(&"presentation")
	_expect_equal(
		failures,
		first.next_u32(&"job_resolution"),
		untouched_job_value,
		"表现流的额外调用不得改变Job结算流。"
	)
	if first.next_u32(&"combat") == first.next_u32(&"information"):
		failures.append("不同具名流的派生序列不应相同。")
	_expect_equal(failures, first.next_u32(&"unknown_stream"), -1, "未声明的随机流应被拒绝。")

	first.next_u32(&"wilderness_challenge")
	first.next_u32(&"wilderness_challenge")
	var snapshot := first.get_state_snapshot()
	var expected_continuation := first.next_u32(&"wilderness_challenge")
	var restored := RandomStreamService.new()
	var restore_errors := restored.restore_state(snapshot)
	if not restore_errors.is_empty():
		failures.append("合法随机流快照应能恢复：%s" % " | ".join(restore_errors))
	else:
		_expect_equal(
			failures,
			restored.next_u32(&"wilderness_challenge"),
			expected_continuation,
			"恢复后的随机流必须从原位置继续。"
		)


func _test_session_integration(failures: Array[String]) -> void:
	var session := SimulationSession.new()
	var errors := session.initialize(271828)
	if not errors.is_empty():
		failures.append("含ID和随机服务的模拟会话应成功启动。")
		return
	_expect_equal(failures, session.allocate_runtime_id(), 794, "批次6内容点与建局事件完成后，首个外部分配ID应为794（P3-B 加入 64 酒馆导致运行ID整体位移 +136）。")
	_expect_equal(failures, session.allocate_runtime_id(), 795, "会话运行ID应稳定递增。")
	var overview := session.get_world_overview()
	_expect_equal(failures, overview.next_runtime_id, 796, "只读快照应显示外部分配后的下一运行ID。")
	_expect_equal(failures, overview.random_algorithm_version, &"pcg32-v1", "只读快照应显示随机算法版本。")
	_expect_equal(failures, overview.random_stream_count, 17, "只读快照应显示具名流数量。")
	var random_snapshot := session.get_random_stream_state_snapshot()
	_expect_equal(failures, random_snapshot.get("root_seed"), 271828, "随机流快照应保存根种子。")


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
