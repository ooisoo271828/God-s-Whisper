extends SceneTree

# 批次5 5A-5H 验证（T1 敏捷：主路径 + 拒绝路径 + 聚合；集成短窗口 24 月）
# A. InfoItem 生命周期（迁移/合并/过期）  B. 知识进度（5D）  C. 感知与调查（5E/5F）  D. 集成
const INFO_ITEM_SCRIPT := preload("res://src/sim/state/characters/character_info_item_state.gd")
const TRACE_SCRIPT := preload("res://src/sim/state/world/perceptible_trace_state.gd")
const PERCEPTION_SCRIPT := preload("res://src/sim/cognition/perception_service.gd")
const DEATH_SCRIPT := preload("res://src/sim/characters/character_death_service.gd")
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const HEALTH_AUDIT_SCRIPT := preload("res://src/sim/diagnostics/simulation_health_audit_service.gd")
const VIBRANCY_AUDIT_SCRIPT := preload("res://src/sim/vibrancy/vibrancy_audit_service.gd")

const DEFAULT_SEED: int = 271828
const SHORT_MONTHS: int = 24

var _failures: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	print("==== 批次5 InfoItem/感知/认知验证开始 ====")
	var catalog: Variant = _load_catalog()
	if catalog == null:
		_finish(false)
		return
	_verify_info_lifecycle(catalog)
	_verify_knowledge_progress(catalog)
	_verify_perception(catalog)
	_verify_integration(catalog)
	if _failures.is_empty():
		print("==== 验证结果: PASS ====")
		quit(0)
	else:
		print("==== 验证结果: FAIL ====")
		for f: String in _failures:
			print("  - %s" % f)
		quit(1)


func _load_catalog() -> Variant:
	var cfg := ConfigService.new()
	var cres := cfg.load_default_manifest()
	if cres == null or not cres.is_success():
		print("VERIFY_ERROR 配置加载失败")
		return null
	return cres.catalog


func _new_session(seed: int) -> Variant:
	var s := SimulationSession.new()
	var e: Array[String] = s.initialize(seed)
	if not e.is_empty():
		print("VERIFY_ERROR session.init: %s" % " | ".join(e))
		return null
	return s


func _run_months(session: Variant, months: int) -> bool:
	var controller: Variant = RUN_CONTROLLER_SCRIPT.new(session)
	controller.set_display_speed(&"instant")
	controller.run_continuously()
	var done := 0
	var ok := true
	while done < months and ok:
		for _p: int in range(6):
			if not controller.update(0.0):
				ok = false
				break
		if not ok:
			break
		done += 1
	controller.pause()
	var flow: Dictionary = session.get_flow_control_state()
	if flow.get("status") == &"error_paused":
		print("VERIFY_ERROR 运行在 month=%d 过早停止: %s" % [done, flow.get("last_error_code")])
		return false
	return true


# ---------- A. InfoItem 生命周期（5B/5C） ----------
func _verify_info_lifecycle(catalog: Variant) -> void:
	print("--- A. InfoItem 生命周期 ---")
	var s: Variant = _new_session(DEFAULT_SEED)
	if s == null:
		return
	var w: Variant = s.get_world_state_reference()
	var oid: int = int(w.organizations.get_runtime_ids()[0])
	var org: Variant = w.organizations.get_organization(oid)
	var member: Variant = null
	for mid: int in org.member_character_runtime_ids:
		var ch: Variant = w.characters.get_character(mid)
		if ch != null and ch.life_state == &"alive":
			member = ch
			break
	if member == null:
		_failures.append("A: 无活成员")
		return
	var cognition: Variant = member.decision_state.cognition
	# 兼容入口：hear_rumor -> InfoItem
	cognition.hear_rumor(w, member.runtime_id, {
		"event_type": "combat_resolved", "actor_id": 42, "item_id": 7, "target_id": 0,
		"sim_tick": w.absolute_sim_tick, "importance": "important", "summary": "战斗传闻",
	})
	if cognition.info_items.size() != 1:
		_failures.append("A: hear_rumor 应生成 1 条 InfoItem，实测 %d" % cognition.info_items.size())
	var item0: Variant = cognition.info_items[0]
	if item0.kind != &"rumor" or int(item0.subject_runtime_id) != 42 or int(item0.object_runtime_id) != 7 or String(item0.value_tier) != "medium":
		_failures.append("A: InfoItem 映射错误（kind/subject/object/tier）")
	# 合并：同 merge_key（rumor:42:combat_resolved）再 hear -> 替换不新增
	cognition.hear_rumor(w, member.runtime_id, {
		"event_type": "combat_resolved", "actor_id": 42, "item_id": 7, "target_id": 0,
		"sim_tick": w.absolute_sim_tick + 1440, "importance": "critical", "summary": "更新",
	})
	if cognition.info_items.size() != 1:
		_failures.append("A: 同合并键应替换不新增（%d 条）" % cognition.info_items.size())
	if String(cognition.info_items[0].value_tier) != "high":
		_failures.append("A: 合并应刷新价值层")
	# 不同合并键 -> 新增
	cognition.hear_rumor(w, member.runtime_id, {
		"event_type": "wilderness_challenge", "actor_id": 43, "item_id": 0, "target_id": 0,
		"sim_tick": w.absolute_sim_tick + 2880, "importance": "general", "summary": "另一传闻",
	})
	if cognition.info_items.size() != 2:
		_failures.append("A: 不同合并键应新增（%d 条）" % cognition.info_items.size())
	# 过期清理（初始 absolute_sim_tick=0，设非负小过期值再清理）
	for existing: RefCounted in cognition.info_items:
		existing.expires_sim_tick = 100
	cognition.expire_due(101)
	if not cognition.info_items.is_empty():
		_failures.append("A: 过期应清理干净")
	print("A: 迁移-映射-合并替换-新增-过期清理 全过")


# ---------- B. 知识进度（5D） ----------
func _verify_knowledge_progress(catalog: Variant) -> void:
	print("--- B. 知识进度 ---")
	var s: Variant = _new_session(DEFAULT_SEED)
	if s == null:
		return
	var w: Variant = s.get_world_state_reference()
	var oid: int = int(w.organizations.get_runtime_ids()[0])
	var org: Variant = w.organizations.get_organization(oid)
	var member: Variant = null
	for mid: int in org.member_character_runtime_ids:
		var ch: Variant = w.characters.get_character(mid)
		if ch != null and ch.life_state == &"alive":
			member = ch
			break
	if member == null or member.knowledge_state == null:
		_failures.append("B: 无活成员或知识状态")
		return
	var ks: Variant = member.knowledge_state
	ks.add_progress(&"technique", &"t_combat", 60, &"study", w.absolute_sim_tick)
	ks.add_progress(&"technique", &"t_combat", 60, &"study", w.absolute_sim_tick + 1440)
	# 120 -> 升一档（1->2），progress 余 20
	if ks.get_knowledge_level(&"technique", &"t_combat") != 2:
		_failures.append("B: 进度满 100 应升档，实测 level=%d" % ks.get_knowledge_level(&"technique", &"t_combat"))
	var entry: Dictionary = ks.to_canonical_dict().get("entries", [])[0]
	if int(entry.get("progress", 0)) != 20:
		_failures.append("B: 升档后进度应余 20，实测 %d" % int(entry.get("progress", 0)))
	print("B: 进度累加-升档-余量 全过")


# ---------- C. 感知与调查（5E/5F） ----------
func _verify_perception(catalog: Variant) -> void:
	print("--- C. 感知点生成与调查解释 ---")
	var perception: Variant = PERCEPTION_SCRIPT.new(catalog)
	var s: Variant = _new_session(DEFAULT_SEED)
	if s == null:
		return
	var w: Variant = s.get_world_state_reference()
	var oid: int = int(w.organizations.get_runtime_ids()[0])
	var org: Variant = w.organizations.get_organization(oid)
	var member: Variant = null
	for mid: int in org.member_character_runtime_ids:
		var ch: Variant = w.characters.get_character(mid)
		if ch != null and ch.life_state == &"alive":
			member = ch
			break
	if member == null:
		_failures.append("C: 无活成员")
		return
	# 构造战斗痕迹（世界侧）并调查
	var trace: Variant = TRACE_SCRIPT.new()
	trace.runtime_id = w.allocate_runtime_id()
	trace.trace_kind = &"combat_trace"
	trace.location_runtime_id = int(member.location_runtime_id)
	trace.carrier_kind = &"location"
	trace.carrier_runtime_id = int(member.location_runtime_id)
	trace.signature = &"combat"
	trace.strength = 5
	trace.created_sim_tick = w.absolute_sim_tick
	trace.expires_sim_tick = w.absolute_sim_tick + 3 * 30 * 1440
	trace.summary = "此处发生过战斗"
	if not w.traces.add(trace):
		_failures.append("C: 痕迹加入失败")
		return
	var r: Dictionary = perception.investigate_trace(w, member, int(trace.runtime_id))
	if not bool(r.get("accepted", false)):
		_failures.append("C: 调查失败: %s" % str(r.get("reason_code")))
	elif String(r.get("precision", "")) != "vague":
		_failures.append("C: 无知识者应得 vague，实测 %s" % str(r.get("precision")))
	else:
		var found := false
		for item: RefCounted in member.decision_state.cognition.info_items:
			if item.kind == &"trace" and int(item.subject_runtime_id) == int(trace.runtime_id):
				found = true
		if not found:
			_failures.append("C: 调查结果未进入认知")
	# 拒绝路径：调查者不在痕迹位置
	member.location_runtime_id = int(member.location_runtime_id) + 99999
	var r2: Dictionary = perception.investigate_trace(w, member, int(trace.runtime_id))
	if bool(r2.get("accepted", false)):
		_failures.append("C: 不在痕迹位置应拒绝")
	member.location_runtime_id = int(org.base_location_runtime_id)
	# 死亡异象：死亡产生局部 trace + 同地角色 omen InfoItem
	var victim: Variant = null
	for mid: int in org.member_character_runtime_ids:
		var ch: Variant = w.characters.get_character(mid)
		if ch != null and ch.life_state == &"alive" and ch.runtime_id != member.runtime_id:
			victim = ch
			break
	if victim != null:
		victim.location_runtime_id = int(member.location_runtime_id)
		var death: Variant = DEATH_SCRIPT.new()
		var dresult: Dictionary = death.settle_death(w, int(victim.runtime_id), &"test_death", 0)
		if not bool(dresult.get("changed", false)):
			_failures.append("C: 死亡结算失败")
		else:
			var omen_found := false
			for item: RefCounted in member.decision_state.cognition.info_items:
				if item.kind == &"omen":
					omen_found = true
			if not omen_found:
				_failures.append("C: 同地角色未感知陨落异象")
	print("C: 痕迹调查(vague)-拒绝路径-死亡异象感知 全过")


# ---------- D. 集成短窗口 ----------
func _verify_integration(catalog: Variant) -> void:
	print("--- D. 集成 %d 月（确定性/存读档/1:1:1/信息审计） ---" % SHORT_MONTHS)
	var s1: Variant = _new_session(DEFAULT_SEED)
	if s1 == null:
		return
	if not _run_months(s1, SHORT_MONTHS):
		_failures.append("D: 集成运行失败")
		return
	var h1: String = s1.calculate_state_hash()
	var audit: Variant = HEALTH_AUDIT_SCRIPT.new()
	var report: Dictionary = audit.build_report(s1, SHORT_MONTHS)
	var metrics: Dictionary = report.get("metrics", {})
	var trace_count: int = int(metrics.get("perceptible_trace_count", 0))
	var info_total: int = int(metrics.get("info_item_total", 0))
	var investigate: int = int(metrics.get("investigate_behavior_count", 0))
	var knowledge_entries: int = int(metrics.get("knowledge_entry_total", 0))
	print("D-信息: 感知点=%d InfoItem=%d 调查=%d 知识条目=%d" % [trace_count, info_total, investigate, knowledge_entries])
	if not (report.get("failures", []) as Array).is_empty():
		_failures.append("D: 健康审计失败: %s" % str(report.get("failures")))
	# 确定性
	s1.reset(DEFAULT_SEED)
	if not _run_months(s1, SHORT_MONTHS):
		_failures.append("D: 二次运行失败")
		return
	var h2: String = s1.calculate_state_hash()
	if h1 != h2:
		_failures.append("D: 确定性失败 h1=%s h2=%s" % [h1, h2])
	else:
		print("D: 确定性 OK")
	# 存读档等价
	var tmp := "user://_verify_5_save.tmp"
	var e1: Array[String] = s1.save_game(tmp)
	if not e1.is_empty():
		_failures.append("D: 存档失败: %s" % " | ".join(e1))
	else:
		var load_errors: Array[String] = s1.load_game(tmp)
		if not load_errors.is_empty():
			_failures.append("D: 读档失败: %s" % " | ".join(load_errors))
		else:
			var h3: String = s1.calculate_state_hash()
			if h3 != h2:
				_failures.append("D: 存读档哈希不一致 前=%s 后=%s" % [h2, h3])
			else:
				print("D: 存读档等价 OK")
	# 1:1:1
	var vaudit: Variant = VIBRANCY_AUDIT_SCRIPT.new()
	var vreport: Dictionary = vaudit.build_report(s1, SHORT_MONTHS, 40)
	var dist: Dictionary = vreport.get("metrics", {}).get("global_behavior_distribution", {})
	var cult := 0; var acq := 0; var soc := 0
	for key: Variant in dist.keys():
		var k := String(key)
		var v := int(dist[k])
		if k in ["cultivate", "study_technique", "recover"]: cult += v
		elif k in ["gather_resource", "move_resource", "move_explore", "attempt_challenge", "move_hunt", "wilderness_challenge", "investigate_trace", "scan_storage"]: acq += v
		elif k in ["socialize", "mentor", "information", "organization_management", "organization_task_pickup", "organization_task_deliver"]: soc += v
	print("D-1:1:1 (%d月): cult=%d acq=%d soc=%d" % [SHORT_MONTHS, cult, acq, soc])
	if cult <= 0 or acq <= 0 or soc <= 0:
		_failures.append("D: 1:1:1 退化（某柱为0）")


func _finish(ok: bool) -> void:
	quit(0 if ok else 1)
