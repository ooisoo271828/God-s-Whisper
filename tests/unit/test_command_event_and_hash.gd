extends RefCounted


func run() -> Array[String]:
	var failures: Array[String] = []
	_test_accepted_and_rejected_commands(failures)
	_test_stale_command_and_cause_refs(failures)
	_test_stable_event_order(failures)
	_test_canonical_serialization(failures)
	_test_state_hash_determinism(failures)
	_test_session_reset(failures)
	return failures


func _test_accepted_and_rejected_commands(failures: Array[String]) -> void:
	var session := _new_session(failures, 271828)
	if session == null:
		return
	var initial := session.get_world_overview()
	_expect_equal(failures, initial.event_count, 2, "新世界应记录初始化和建局事件。")
	_expect_equal(failures, initial.last_event_id, 793, "建局事件应位于全部初始对象、目标、任职、报告和物品之后（P3-B 导致事件ID整体位移 +136）。")
	_expect_equal(failures, initial.state_hash.length(), 64, "权威状态哈希应为64位十六进制SHA-256。")

	var accepted := session.submit_advance_time(1440)
	if not accepted.is_accepted():
		failures.append("合法时间推进命令应被接受。")
		return
	_expect_equal(failures, accepted.command.command_id, 794, "首个命令ID应紧随建局事件。")
	_expect_equal(failures, accepted.event.event_id, 795, "首个命令产生的事件应紧随命令ID。")
	_expect_equal(failures, accepted.event.event_type, &"time_advanced", "合法命令应产生time_advanced事件。")
	_expect_equal(failures, accepted.event.source_command_id, accepted.command.command_id, "事件必须引用源命令。")
	_expect_equal(failures, accepted.event.structured_payload.get("from_tick"), 0, "事件应记录推进前时间。")
	_expect_equal(failures, accepted.event.structured_payload.get("to_tick"), 1440, "事件应记录推进后时间。")

	var hash_before_rejection := session.calculate_state_hash()
	var rejected := session.submit_advance_time(0)
	if rejected.is_accepted():
		failures.append("零增量时间推进命令必须被拒绝。")
	_expect_equal(failures, rejected.validation.result_code, &"invalid_delta_value", "拒绝结果应说明无效增量。")
	_expect_equal(failures, rejected.event.event_type, &"command_rejected", "拒绝也必须产生可观察事件。")
	_expect_equal(failures, rejected.event.source_command_id, rejected.command.command_id, "拒绝事件必须引用源命令。")
	_expect_equal(failures, session.get_world_overview().absolute_sim_tick, 1440, "拒绝命令不得改变时间。")
	if session.calculate_state_hash() == hash_before_rejection:
		failures.append("拒绝事件和ID推进属于权威状态，状态哈希应改变。")


func _test_stale_command_and_cause_refs(failures: Array[String]) -> void:
	var stale_session := _new_session(failures, 7)
	if stale_session == null:
		return
	var stale := stale_session.create_advance_time_command(1)
	var intervening := stale_session.submit_advance_time(1)
	if not intervening.is_accepted():
		failures.append("用于制造版本变化的命令应被接受。")
		return
	var stale_result := stale_session.submit_command(stale)
	if stale_result.is_accepted():
		failures.append("创建时间或版本过期的命令必须被拒绝。")
	if not stale_result.validation.error_codes.has(&"stale_created_at_tick"):
		failures.append("过期命令应报告stale_created_at_tick。")
	if not stale_result.validation.error_codes.has(&"stale_time_version"):
		failures.append("过期命令应报告stale_time_version。")

	var cause_session := _new_session(failures, 8)
	if cause_session == null:
		return
	var command := cause_session.create_advance_time_command(5)
	command.cause_refs = PackedInt64Array([1])
	var result := cause_session.submit_command(command)
	if not result.is_accepted():
		failures.append("引用已存在事件的命令应被接受。")
	else:
		_expect_equal(failures, result.event.direct_cause_event_ids, PackedInt64Array([1]), "领域事件必须保留直接原因事件引用。")


func _test_stable_event_order(failures: Array[String]) -> void:
	var queue := StableEventQueue.new()
	var events: Array[DomainEvent] = [
		_make_event(1, 10, 0, 0, 1, 1),
		_make_event(2, 10, 0, 0, 1, 2),
		_make_event(3, 10, 0, 0, 2, 3),
		_make_event(4, 10, 0, 1, 0, 4),
		_make_event(5, 10, 1, 0, 0, 5),
		_make_event(6, 11, 0, 0, 0, 6),
	]
	for index: int in [5, 3, 1, 4, 2, 0]:
		if not queue.schedule(events[index]):
			failures.append("合法事件应能进入待处理队列。")
	if queue.schedule(events[0]):
		failures.append("待处理队列必须拒绝重复事件ID。")
	var duplicate_sequence := _make_event(7, 12, 0, 0, 0, 1)
	if queue.schedule(duplicate_sequence):
		failures.append("待处理队列必须拒绝重复全局创建序号。")
	var due := queue.pop_due(10)
	var actual_ids: Array[int] = []
	for event: DomainEvent in due:
		actual_ids.append(event.event_id)
	_expect_equal(failures, actual_ids, [1, 2, 3, 4, 5], "同刻事件必须按五段稳定键排序。")
	_expect_equal(failures, queue.get_pending_count(), 1, "尚未到期的事件应留在队列。")


func _test_canonical_serialization(failures: Array[String]) -> void:
	var first := {"b": 2, "a": 1}
	var second := {"a": 1, "b": 2}
	_expect_equal(failures, CanonicalJsonSerializer.serialize(first), "{\"a\":1,\"b\":2}", "规范化序列化必须按键排序。")
	_expect_equal(failures, CanonicalJsonSerializer.serialize(first), CanonicalJsonSerializer.serialize(second), "字典插入顺序不得影响规范文本。")
	_expect_equal(failures, CanonicalJsonSerializer.sha256(first), "43258cff783fe7036d8a43033f830adfc60ec037382473548ac742b888292777", "规范状态哈希应匹配黄金值。")


func _test_state_hash_determinism(failures: Array[String]) -> void:
	var first := _new_session(failures, 42)
	var second := _new_session(failures, 42)
	var different_seed := _new_session(failures, 43)
	if first == null or second == null or different_seed == null:
		return
	_expect_equal(failures, first.calculate_state_hash(), second.calculate_state_hash(), "相同输入的新世界必须具有相同状态哈希。")
	if first.calculate_state_hash() == different_seed.calculate_state_hash():
		failures.append("不同世界种子应产生不同状态哈希。")

	var before_presentation := first.calculate_state_hash()
	first.draw_random_u32(&"presentation")
	_expect_equal(failures, first.calculate_state_hash(), before_presentation, "纯表现随机流不得改变权威状态哈希。")
	first.draw_random_u32(&"job_resolution")
	if first.calculate_state_hash() == before_presentation:
		failures.append("规则随机流推进必须改变权威状态哈希。")

	var left := _new_session(failures, 99)
	var right := _new_session(failures, 99)
	if left == null or right == null:
		return
	left.submit_advance_time(60)
	right.submit_advance_time(60)
	_expect_equal(failures, left.calculate_state_hash(), right.calculate_state_hash(), "相同命令序列必须得到相同状态哈希。")


func _test_session_reset(failures: Array[String]) -> void:
	var session := _new_session(failures, 271828)
	if session == null:
		return
	var initial_hash := session.calculate_state_hash()
	session.submit_advance_time(1440)
	if session.calculate_state_hash() == initial_hash:
		failures.append("测试推进后状态哈希应改变。")
	var errors := session.reset(271828)
	if not errors.is_empty():
		failures.append("同种子重置应成功：%s" % " | ".join(errors))
	else:
		_expect_equal(failures, session.calculate_state_hash(), initial_hash, "同种子重置应恢复相同初始权威状态。")
		_expect_equal(failures, session.get_world_overview().event_count, 2, "重置后的事件流应重新包含初始化和建局事件。")


func _new_session(failures: Array[String], seed: int) -> SimulationSession:
	var session := SimulationSession.new()
	var errors := session.initialize(seed)
	if not errors.is_empty():
		failures.append("测试会话初始化失败：%s" % " | ".join(errors))
		return null
	return session


func _make_event(event_id: int, due_tick: int, phase: int, event_priority: int, source_id: int, sequence: int) -> DomainEvent:
	var event := DomainEvent.new()
	event.event_id = event_id
	event.event_type = &"test_event"
	event.order_key = StableOrderKey.new()
	event.order_key.due_sim_tick = due_tick
	event.order_key.simulation_phase_priority = phase
	event.order_key.event_type_priority = event_priority
	event.order_key.source_runtime_id = source_id
	event.order_key.creation_sequence = sequence
	return event


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
