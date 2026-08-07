extends SceneTree

# 批次3 / 3A+3B 集成验证脚本（临时，验证后由 git clean 删除）。
# 覆盖不变式：
#  A. 工资服务数学：池充足=纯转账守恒（org池减 = 成员增）、池空=只降发不出负、欠薪台账、tier 接线(L4≠L0)。
#  B. 集成运行无 SCRIPT ERROR + 同种子确定性哈希一致 + 1:1:1 不退化 + 世界仙稻无负数。
#  C. 存读档等价（load 后哈希 == 存档前哈希，且 load 无错）。
const WAGE_SCRIPT := preload("res://src/sim/economy/wage_settlement_service.gd")
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const AUDIT_SCRIPT := preload("res://src/sim/vibrancy/vibrancy_audit_service.gd")

const DEFAULT_SEED: int = 271828
const TARGET_YEARS: int = 5  # 60 月，与 f56e9cc 基线(39.6/43.1/17.3)同窗口对比

const CULTIVATION_TYPES: Array[String] = ["cultivate", "study_technique", "recover"]
const ACQUIRE_TYPES: Array[String] = ["gather_resource", "move_resource", "move_explore", "attempt_challenge", "move_hunt", "wilderness_challenge", "investigate_trace", "scan_storage"]
const SOCIAL_TYPES: Array[String] = ["socialize", "mentor", "information", "organization_management", "organization_task_pickup", "organization_task_deliver"]
const WORKLOAD_DAYS: Dictionary = {
	"cultivate": 30, "study_technique": 5, "recover": 15,
	"gather_resource": 15, "move_resource": 15, "move_explore": 15, "attempt_challenge": 15, "move_hunt": 15, "wilderness_challenge": 15,
	"socialize": 7, "mentor": 7, "information": 10, "organization_management": 15, "organization_task_pickup": 10, "organization_task_deliver": 10,
}
const TRAVEL_TYPES: Array[String] = ["move"]

var _failures: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	print("==== 批次3 3A+3B 验证开始 ====")
	var catalog: Variant = _load_catalog()
	if catalog == null:
		_finish(false)
		return

	_verify_wage_math(catalog)
	_verify_integration_and_determinism(catalog)
	_verify_save_load()

	if _failures.is_empty():
		print("==== 验证结果: PASS（全部不变式成立）====")
		quit(0)
	else:
		print("==== 验证结果: FAIL ====")
		for f: String in _failures:
			print("  - %s" % f)
		quit(1)


func _load_catalog() -> Variant:
	var cfg := ConfigService.new()
	var cres := cfg.load_default_manifest()
	if cres == null:
		print("VERIFY_ERROR 配置加载失败: 返回 null")
		return null
	if not cres.is_success():
		print("VERIFY_ERROR 配置加载失败: errors=%s" % str(cres.errors))
		return null
	return cres.catalog


func _new_session(seed: int) -> Variant:
	var s := SimulationSession.new()
	var e := s.initialize(seed)
	if not e.is_empty():
		print("VERIFY_ERROR session.init: %s" % " | ".join(e))
		return null
	return s


func _month_count() -> int:
	var calendar := CalendarService.new()
	if not calendar.load_default_tables().is_empty():
		return 0
	return calendar.get_month_count_before_year(TARGET_YEARS)


func _run_months(session: Variant, months: int) -> bool:
	var controller: Variant = RUN_CONTROLLER_SCRIPT.new(session)
	controller.set_display_speed(&"instant")
	controller.run_continuously()
	var target := _month_count() if months <= 0 else months
	var done := 0
	var ok := true
	while done < target and ok:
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


# ---------- A. 工资服务数学 ----------
func _verify_wage_math(catalog: Variant) -> void:
	print("--- A. 工资服务数学 ---")
	var wage: Variant = WAGE_SCRIPT.new(catalog)
	var werrs: Array = wage.get_errors()
	if not werrs.is_empty():
		_failures.append("工资服务初始化错误: %s" % " | ".join(werrs))
		return

	# 充足池场景
	var s_suff: Variant = _new_session(DEFAULT_SEED)
	if s_suff != null:
		var w: Variant = s_suff.get_world_state_reference()
		var oid0: int = -1
		for oid in w.organizations.get_runtime_ids():
			oid0 = int(oid)
			break
		if oid0 < 0:
			_failures.append("A: 场景无宗门，无法验证")
		else:
			var org: Variant = w.organizations.get_organization(oid0)
			org.resources["immortal_rice_units"] = 100000
			org.resources.erase("deferred_wage_rice")
			var before := _snapshot_org(w, oid0)
			wage.settle_quarter(w)
			var after := _snapshot_org(w, oid0)
			var transfer: int = int(after.member_rice) - int(before.member_rice)
			if after.pool != before.pool - transfer:
				_failures.append("A-SUFF: 转账不守恒 池减=%d 成员增=%d" % [before.pool - after.pool, transfer])
			if transfer > before.pool:
				_failures.append("A-SUFF: 支付超过池 支付=%d 池=%d" % [transfer, before.pool])
			if after.pool < 0:
				_failures.append("A-SUFF: 池变负=%d" % after.pool)
			if after.deferred != 0:
				_failures.append("A-SUFF: 充足池却记欠薪=%d" % after.deferred)
			for mid: int in after.member_rice_map.keys():
				if int(after.member_rice_map[mid]) < 0:
					_failures.append("A-SUFF: 成员%d 仙稻变负=%d" % [mid, after.member_rice_map[mid]])
			# tier 接线：宗主(L4=280) 应高于 外门(L0=7)
			var leader_gain: int = int(after.member_rice_map.get(org.manager_character_runtime_id, 0)) - int(before.member_rice_map.get(org.manager_character_runtime_id, 0))
			if leader_gain != 280:
				_failures.append("A-SUFF: 宗主档位工资应为280，实测=%d" % leader_gain)
			# 找一个非宗主活成员，其增益应为 7
			var found_l0 := false
			for mid: int in after.member_rice_map.keys():
				if mid != org.manager_character_runtime_id:
					var g := int(after.member_rice_map[mid]) - int(before.member_rice_map.get(mid, 0))
					if g == 7:
						found_l0 = true
						break
			if not found_l0:
				_failures.append("A-SUFF: 未检测到 L0 外门工资=7 的成员")
			print("A-SUFF: 池前=%d 池后=%d 成员增=%d 欠薪=%d 宗主增=%d" % [before.pool, after.pool, transfer, after.deferred, leader_gain])

	# 空池（不足）场景
	var s_insuf: Variant = _new_session(DEFAULT_SEED)
	if s_insuf != null:
		var w2: Variant = s_insuf.get_world_state_reference()
		var oid1: int = -1
		for oid in w2.organizations.get_runtime_ids():
			oid1 = int(oid)
			break
		if oid1 >= 0:
			var org2: Variant = w2.organizations.get_organization(oid1)
			org2.resources["immortal_rice_units"] = 0
			org2.resources.erase("deferred_wage_rice")
			var before2 := _snapshot_org(w2, oid1)
			wage.settle_quarter(w2)
			var after2 := _snapshot_org(w2, oid1)
			if after2.pool != 0:
				_failures.append("A-INSUF: 空池未保持0，实测=%d" % after2.pool)
			if after2.member_rice != before2.member_rice:
				_failures.append("A-INSUF: 空池仍发薪，成员增=%d" % (after2.member_rice - before2.member_rice))
			if after2.deferred <= before2.deferred:
				_failures.append("A-INSUF: 空池未记欠薪（前=%d 后=%d）" % [before2.deferred, after2.deferred])
			print("A-INSUF: 池后=%d 成员增=%d 欠薪增=%d" % [after2.pool, after2.member_rice - before2.member_rice, after2.deferred - before2.deferred])


func _snapshot_org(world: Variant, oid: int) -> Dictionary:
	var org: Variant = world.organizations.get_organization(oid)
	var pool: int = int(org.resources.get("immortal_rice_units", 0))
	var deferred: int = int(org.resources.get("deferred_wage_rice", 0))
	var member_rice := 0
	var member_rice_map := {}
	var per_member_gain := {}
	for mid: int in org.member_character_runtime_ids:
		var ch: Variant = world.characters.get_character(mid)
		if ch != null and ch.life_state == &"alive":
			var rice: int = int(ch.cultivation_state.immortal_rice_units)
			member_rice += rice
			member_rice_map[mid] = rice
	return {"pool": pool, "deferred": deferred, "member_rice": member_rice, "member_rice_map": member_rice_map, "per_member_gain": per_member_gain}


# ---------- B. 集成 + 确定性 + 1:1:1 ----------
func _verify_integration_and_determinism(catalog: Variant) -> void:
	print("--- B. 集成运行 + 确定性 ---")
	var s1: Variant = _new_session(DEFAULT_SEED)
	if s1 == null:
		return
	if not _run_months(s1, 0):
		_failures.append("B: 集成运行失败")
		return
	var w1: Variant = s1.get_world_state_reference()
	var wage_events: int = _count_wage_events(w1)
	if wage_events == 0:
		_failures.append("B: 运行中未检测到工资事件（3B 季触发可能未点火）")
	else:
		print("B: 检测到工资事件 %d 条" % wage_events)
	if not _scan_no_negative(w1):
		_failures.append("B: 世界仙稻出现负数（org池或成员）")
	var h1: String = s1.calculate_state_hash()
	print("B: 状态哈希 h1=%s" % h1)

	# 确定性：reset 同种子再跑一次
	s1.reset(DEFAULT_SEED)
	if not _run_months(s1, 0):
		_failures.append("B: 二次运行失败")
		return
	var h2: String = s1.calculate_state_hash()
	if h1 != h2:
		_failures.append("B: 确定性失败 h1=%s h2=%s" % [h1, h2])
	else:
		print("B: 确定性 OK (h1==h2)")

	# 1:1:1 不退化
	_report_111(catalog, s1, _month_count())


func _count_wage_events(world: Variant) -> int:
	var n := 0
	for e: Dictionary in world.event_store.to_canonical_array():
		var et := String(e.get("event_type", ""))
		if et == "organization_wage_paid" or et == "organization_wage_deferred":
			n += 1
	return n


func _scan_no_negative(world: Variant) -> bool:
	for oid in world.organizations.get_runtime_ids():
		var org: Variant = world.organizations.get_organization(oid)
		if int(org.resources.get("immortal_rice_units", 0)) < 0:
			return false
		if int(org.resources.get("deferred_wage_rice", 0)) < 0:
			return false
	for cid in world.characters.get_runtime_ids():
		var c: Variant = world.characters.get_character(cid)
		if c == null or c.life_state == &"dead":
			continue
		if int(c.cultivation_state.immortal_rice_units) < 0:
			return false
	return true


func _report_111(catalog: Variant, session: Variant, months: int) -> void:
	var audit: Variant = AUDIT_SCRIPT.new()
	var report: Dictionary = audit.build_report(session, months, 40)
	var m: Dictionary = report.get("metrics", {})
	var dist: Dictionary = m.get("global_behavior_distribution", {})
	var cult := 0; var acq := 0; var soc := 0; var travel := 0; var other := 0
	for key: Variant in dist.keys():
		var k := String(key)
		var v := int(dist[k])
		if k in CULTIVATION_TYPES: cult += v
		elif k in ACQUIRE_TYPES: acq += v
		elif k in SOCIAL_TYPES: soc += v
		elif k in TRAVEL_TYPES: travel += v
		else: other += v
	var non_travel := cult + acq + soc + other
	var pct := func(x: int) -> float: return 0.0 if non_travel == 0 else 100.0 * float(x) / float(non_travel)
	print("B-1:1:1 (months=%d): cult=%d(%.1f%%) acq=%d(%.1f%%) soc=%d(%.1f%%) travel=%d other=%d" % [
		months, cult, pct.call(cult), acq, pct.call(acq), soc, pct.call(soc), travel, other])
	if cult <= 0 or acq <= 0 or soc <= 0:
		_failures.append("B: 1:1:1 退化（某柱为0）")


# ---------- C. 存读档等价 ----------
func _verify_save_load() -> void:
	print("--- C. 存读档等价 ---")
	var s: Variant = _new_session(DEFAULT_SEED)
	if s == null:
		return
	if not _run_months(s, 0):
		_failures.append("C: 运行失败")
		return
	var h_before: String = s.calculate_state_hash()
	var tmp := "user://_verify_3ab_save.tmp"
	var e1: Array[String] = s.save_game(tmp)
	if not e1.is_empty():
		_failures.append("C: 存档失败: %s" % " | ".join(e1))
		return
	var e2: Array[String] = s.load_game(tmp)
	if not e2.is_empty():
		_failures.append("C: 读档失败: %s" % " | ".join(e2))
		return
	var h_after: String = s.calculate_state_hash()
	if h_before != h_after:
		_failures.append("C: 存读档哈希不一致 前=%s 后=%s" % [h_before, h_after])
	else:
		print("C: 存读档等价 OK (h_before==h_after=%s)" % h_before)


func _finish(ok: bool) -> void:
	quit(0 if ok else 1)
