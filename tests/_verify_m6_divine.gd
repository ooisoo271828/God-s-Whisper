extends SceneTree

## M6 玩家循环 T1 验证：神灵干预（位置投物 drop_item / 定向重伤 wound）
## 等级：T1（主路径 + 关键拒绝路径 + 存读档等价）。预算 2 分钟内。

const SESSION_SCRIPT := preload("res://src/app/simulation_session.gd")
const DIVINE_SVC_SCRIPT := preload("res://src/sim/divine/divine_intervention_service.gd")
const CONFIG_SCRIPT := preload("res://src/sim/config/config_service.gd")

var _failures: Array[String] = []

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	_verify_main_path()
	_verify_reject_path()
	_verify_save_load()
	if _failures.is_empty():
		print("VERIFY_M6_ALL_PASS")
	else:
		print("VERIFY_M6_FAILURES: %d" % _failures.size())
		for f: String in _failures:
			print("  FAIL: %s" % f)
	quit(0 if _failures.is_empty() else 1)

## 引导一个已跑到月末暂停（paused_at_month_end）的会话，可提交神灵命令。
func _bootstrap_paused() -> RefCounted:
	var session: RefCounted = SESSION_SCRIPT.new()
	var errors: Array[String] = session.initialize(271828)
	if not errors.is_empty():
		_failures.append("bootstrap 失败: %s" % " | ".join(errors))
		return null
	var r: Variant = session.start_month()
	if not r.is_accepted():
		_failures.append("首月 start_month 失败: %s" % r.validation.result_code)
		return null
	for p in range(6):
		var pr: Variant = session.run_next_simulation_phase()
		if not pr.is_accepted():
			_failures.append("首月阶段 %d 失败: %s" % [p, pr.validation.result_code])
			return null
	var flow: Variant = session.get_flow_control_state()
	if String(flow.get("status", "")) != "paused_at_month_end":
		_failures.append("首月结束状态非 paused_at_month_end: %s" % flow.get("status", "?"))
		return null
	return session

func _first_cell_with_storage(world: Variant) -> int:
	for rid in range(1, 2500):
		var cell: Variant = world.map_state.get_cell(rid)
		if cell != null and int(cell.storage_location_runtime_id) > 0:
			return rid
	return 0

func _first_alive_character(world: Variant) -> int:
	for cid: Variant in world.characters.get_runtime_ids():
		var c: Variant = world.characters.get_character(int(cid))
		if c != null and c.life_state == &"alive":
			return int(cid)
	return 0

func _first_droppable_id() -> StringName:
	var config := CONFIG_SCRIPT.new()
	var result: Variant = config.load_default_manifest()
	if not result.is_success():
		_failures.append("manifest 加载失败: %s" % " | ".join(result.errors))
		return &""
	var svc: RefCounted = DIVINE_SVC_SCRIPT.new(result.catalog)
	var ids: Array[StringName] = svc.get_droppable_item_definition_ids()
	if ids.is_empty():
		_failures.append("可投放物品库为空")
		return &""
	return ids[0]

func _verify_main_path() -> void:
	var session: RefCounted = _bootstrap_paused()
	if session == null:
		return
	var world: Variant = session.get_world_state_reference()
	var cell_rid: int = _first_cell_with_storage(world)
	if cell_rid == 0:
		_failures.append("M: 未找到带仓储的地图格")
		return
	var char_rid: int = _first_alive_character(world)
	if char_rid == 0:
		_failures.append("M: 未找到存活人物")
		return
	var drop_id: StringName = _first_droppable_id()
	if drop_id.is_empty():
		return

	var items_before: int = world.items.to_canonical_array().size()
	var target: Variant = world.characters.get_character(char_rid)
	var hp_before: int = int(target.vital_state.current_hp)
	var injury_before: int = int(target.vital_state.injury_severity)

	# 提交两类神灵干预
	var r1: Variant = session.submit_divine_intervention(&"drop_item", {
		"item_definition_id": String(drop_id), "target_cell_runtime_id": cell_rid})
	if not r1.is_accepted():
		_failures.append("M: 投物命令被拒: %s" % r1.validation.result_code)
		return
	var r2: Variant = session.submit_divine_intervention(&"wound", {
		"target_character_runtime_id": char_rid})
	if not r2.is_accepted():
		_failures.append("M: 重伤命令被拒: %s" % r2.validation.result_code)
		return
	if world.pending_divine_commands.size() != 2:
		_failures.append("M: 待应用队列应为2，实际 %d" % world.pending_divine_commands.size())
		return
	print("M-提交: 投物(%s→格%d) + 重伤(人物%d) 入队 OK" % [drop_id, cell_rid, char_rid])

	# 下月 start_month 应用 pending
	var sm: Variant = session.start_month()
	if not sm.is_accepted():
		_failures.append("M: 下月 start_month 失败: %s" % sm.validation.result_code)
		return

	# 验投物：物品实例化到目标格仓储
	if world.items.to_canonical_array().size() != items_before + 1:
		_failures.append("M: 物品数未+1 (前%d 后%d)" % [items_before, world.items.to_canonical_array().size()])
		return
	var cell: Variant = world.map_state.get_cell(cell_rid)
	var at_loc: Array = world.items.get_items_at_location(int(cell.storage_location_runtime_id))
	var dropped := false
	for it: Variant in at_loc:
		if String(it.definition_id) == String(drop_id):
			dropped = true
	if not dropped:
		_failures.append("M: 投放物品未出现在目标格仓储")
		return

	# 验重伤：HP 下降且不致死、injury_severity=85
	target = world.characters.get_character(char_rid)
	var hp_after: int = int(target.vital_state.current_hp)
	var injury_after: int = int(target.vital_state.injury_severity)
	if hp_after >= hp_before:
		_failures.append("M: 重伤后 HP 未下降 (%d→%d)" % [hp_before, hp_after])
		return
	if target.life_state == &"dead":
		_failures.append("M: 定向重伤致死（违反设计）")
		return
	if injury_after != 85:
		_failures.append("M: injury_severity 应为85，实际 %d" % injury_after)
		return

	# 验因果事件
	var has_drop_ev := false
	var has_wound_ev := false
	for ev: Dictionary in world.event_store.to_canonical_array():
		var et: String = String(ev.get("event_type", ""))
		if et == "divine_intervention":
			var pl: Dictionary = ev.get("structured_payload", {})
			if String(pl.get("intervention_type", "")) == "drop_item":
				has_drop_ev = true
			elif String(pl.get("intervention_type", "")) == "wound":
				has_wound_ev = true
	if not has_drop_ev:
		_failures.append("M: 缺少 drop_item 因果事件")
	if not has_wound_ev:
		_failures.append("M: 缺少 wound 因果事件")

	# 应用后队列清空
	if world.pending_divine_commands.size() != 0:
		_failures.append("M: 应用后队列应清空，实际 %d" % world.pending_divine_commands.size())
		return
	# 队列清空后下月不应再重复应用（幂等）：再 start_month 一次物品数不变
	print("M-应用: HP %d→%d 重伤=%d 投物OK 事件=%s/%s" % [hp_before, hp_after, injury_after, has_drop_ev, has_wound_ev])

func _verify_reject_path() -> void:
	# R1：窗口关闭（idle，未到月末）提交被拒
	var s_idle: RefCounted = SESSION_SCRIPT.new()
	var e0: Array[String] = s_idle.initialize(271828)
	if not e0.is_empty():
		_failures.append("R1: bootstrap 失败")
		return
	var r_idle: Variant = s_idle.submit_divine_intervention(&"wound", {"target_character_runtime_id": 1})
	if r_idle.is_accepted():
		_failures.append("R1: idle 窗口提交竟被接受（应 divine_window_closed）")
	else:
		if String(r_idle.validation.result_code) != "divine_window_closed":
			_failures.append("R1: 拒绝码应为 divine_window_closed，实际 %s" % r_idle.validation.result_code)
		else:
			print("R1-窗口关闭: 拒 OK")

	# R2/R3/R4：月末窗口提交但参数非法
	var s: RefCounted = _bootstrap_paused()
	if s == null:
		return
	var world: Variant = s.get_world_state_reference()
	var cell_rid: int = _first_cell_with_storage(world)
	# R2：非法物品（不在可投放库）
	var r2: Variant = s.submit_divine_intervention(&"drop_item", {
		"item_definition_id": "item_nonexistent_xyz", "target_cell_runtime_id": cell_rid})
	if r2.is_accepted():
		_failures.append("R2: 非法物品竟被接受")
	elif String(r2.validation.result_code) != "divine_drop_item_not_in_library":
		_failures.append("R2: 拒绝码应为 divine_drop_item_not_in_library，实际 %s" % r2.validation.result_code)
	else:
		print("R2-非法物品: 拒 OK")
	# R3：非法格（形状合法的正 id，但 cell 不存在）
	var r3: Variant = s.submit_divine_intervention(&"drop_item", {
		"item_definition_id": String(_first_droppable_id()), "target_cell_runtime_id": 999999})
	if r3.is_accepted():
		_failures.append("R3: 非法格竟被接受")
	elif String(r3.validation.result_code) != "divine_drop_cell_not_found":
		_failures.append("R3: 拒绝码应为 divine_drop_cell_not_found，实际 %s" % r3.validation.result_code)
	else:
		print("R3-非法格: 拒 OK")
	# R4：非法人物（形状合法的正 id，但人物不存在）
	var r4: Variant = s.submit_divine_intervention(&"wound", {"target_character_runtime_id": 999999})
	if r4.is_accepted():
		_failures.append("R4: 非法人物竟被接受")
	elif String(r4.validation.result_code) != "divine_wound_character_not_found":
		_failures.append("R4: 拒绝码应为 divine_wound_character_not_found，实际 %s" % r4.validation.result_code)
	else:
		print("R4-非法人物: 拒 OK")

func _verify_save_load() -> void:
	var s: RefCounted = _bootstrap_paused()
	if s == null:
		return
	var world: Variant = s.get_world_state_reference()
	var cell_rid: int = _first_cell_with_storage(world)
	var char_rid: int = _first_alive_character(world)
	var drop_id: StringName = _first_droppable_id()
	if cell_rid == 0 or char_rid == 0 or drop_id.is_empty():
		_failures.append("SL: 前置资源缺失，跳过")
		return
	# 提交 pending（尚未应用）
	s.submit_divine_intervention(&"drop_item", {"item_definition_id": String(drop_id), "target_cell_runtime_id": cell_rid})
	s.submit_divine_intervention(&"wound", {"target_character_runtime_id": char_rid})
	if world.pending_divine_commands.size() != 2:
		_failures.append("SL: 提交后队列应为2")
		return
	var before_canonical: Array = []
	for cmd: Variant in world.pending_divine_commands:
		before_canonical.append(cmd.to_canonical_dict())

	var tmp := "user://verify_m6_save.bin"
	var save_err: Array[String] = s.save_game(tmp)
	if not save_err.is_empty():
		_failures.append("SL: 存档失败: %s" % " | ".join(save_err))
		return
	var h_pre: String = s.calculate_state_hash()

	var s2: RefCounted = SESSION_SCRIPT.new()
	var load_err: Array[String] = s2.load_game(tmp)
	if not load_err.is_empty():
		_failures.append("SL: 读档失败: %s" % " | ".join(load_err))
		return
	var world2: Variant = s2.get_world_state_reference()
	if world2.pending_divine_commands.size() != 2:
		_failures.append("SL: 读档后队列应为2，实际 %d" % world2.pending_divine_commands.size())
		return
	var after_canonical: Array = []
	for cmd: Variant in world2.pending_divine_commands:
		after_canonical.append(cmd.to_canonical_dict())
	if String(JSON.stringify(after_canonical)) != String(JSON.stringify(before_canonical)):
		_failures.append("SL: 存读档 pending 命令不一致")
		return
	var h_post: String = s2.calculate_state_hash()
	if h_post != h_pre:
		_failures.append("SL: 存读档哈希不一致 前=%s 后=%s" % [h_pre, h_post])
		return
	print("SL-存读档: 等价 OK（pending=%d，哈希=%s..）" % [world2.pending_divine_commands.size(), h_post.substr(0, 8)])
