extends SceneTree

# 批次3 / 3C 任务配额验证脚本（临时，未跟踪）。
# 覆盖不变式：
#  A. 配额数学：配额表加载、上限计算 ceil(cells*permille/1000)、可用判定、发布计数、跨季重置。
#  B. 报酬结算（转移支付）：池足=全额转账（世界总量不变）、池不足=降发+欠账台账+事件、绝不负数。
#  C. 集成：62 月无 SCRIPT ERROR + 季度发布数≤上限（事件重建对比状态字段）+ 报酬事件存在
#     + 确定性 h1==h2 + 存读档等价 + 1:1:1 不退化。
const TASK_SERVICE_SCRIPT := preload("res://src/sim/organizations/organization_task_service.gd")
const TASK_EXEC_SCRIPT := preload("res://src/sim/organizations/organization_task_execution_service.gd")
const TASK_STATE_SCRIPT := preload("res://src/sim/state/organizations/organization_task_state.gd")
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const AUDIT_SCRIPT := preload("res://src/sim/vibrancy/vibrancy_audit_service.gd")

const DEFAULT_SEED: int = 271828
const TARGET_YEARS: int = 5  # 62 月，与 3A/3B 基线同窗口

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
	print("==== 批次3 3C 任务配额验证开始 ====")
	var catalog: Variant = _load_catalog()
	if catalog == null:
		_finish(false)
		return
	_verify_quota_math(catalog)
	_verify_reward_math(catalog)
	_verify_integration(catalog)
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
	var e: Array[String] = s.initialize(seed)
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


# ---------- A. 配额数学 ----------
func _verify_quota_math(catalog: Variant) -> void:
	print("--- A. 配额数学 ---")
	var service: Variant = TASK_SERVICE_SCRIPT.new(catalog)
	var serrs: Array = service.get_errors()
	if not serrs.is_empty():
		_failures.append("A: 任务服务初始化错误: %s" % " | ".join(serrs))
		return
	var s: Variant = _new_session(DEFAULT_SEED)
	if s == null:
		return
	var w: Variant = s.get_world_state_reference()
	var oid: int = int(w.organizations.get_runtime_ids()[0])
	var org: Variant = w.organizations.get_organization(oid)
	# 4 格领地：low=ceil(4*500/1000)=2, medium=ceil(4*200/1000)=1, high=ceil(4*100/1000)=1
	org.territory_cell_runtime_ids.assign([1, 2, 3, 4])
	org.task_quota_usage = {}
	org.task_quota_quarter_key = "q0"
	var quota_low: Dictionary = {"quota_per_cell_permille": 500}
	var quota_medium: Dictionary = {"quota_per_cell_permille": 200}
	var quota_high: Dictionary = {"quota_per_cell_permille": 100}
	# 空配额可发布
	if not service._quota_available(org, &"low", quota_low):
		_failures.append("A: 空配额应可发布 low")
	# 边界：used=cap-1 可发布
	org.task_quota_usage["low"] = 1
	if not service._quota_available(org, &"low", quota_low):
		_failures.append("A: used=cap-1 应可发布 low")
	# used=cap 拒绝
	org.task_quota_usage["low"] = 2
	if service._quota_available(org, &"low", quota_low):
		_failures.append("A: used=cap 应拒绝 low")
	# 中/高档位上限
	if not service._quota_available(org, &"medium", quota_medium):
		_failures.append("A: medium cap=1 空配额应可发布")
	org.task_quota_usage["medium"] = 1
	if service._quota_available(org, &"medium", quota_medium):
		_failures.append("A: medium used=cap 应拒绝")
	if not service._quota_available(org, &"high", quota_high):
		_failures.append("A: high cap=1 空配额应可发布")
	# 跨季重置：q0 -> q1（month_index 3）
	org.task_quota_usage["low"] = 2
	w.flow_state.month_index = 3
	service._sync_quota_quarter(w, org)
	if org.task_quota_quarter_key != "q1" or not org.task_quota_usage.is_empty():
		_failures.append("A: 跨季未重置（key=%s usage=%s）" % [org.task_quota_quarter_key, str(org.task_quota_usage)])
	# 同季不重置
	w.flow_state.month_index = 4
	org.task_quota_usage["low"] = 1
	service._sync_quota_quarter(w, org)
	if org.task_quota_usage.get("low", 0) != 1:
		_failures.append("A: 同季内不应重置 usage")
	print("A: 配额表加载 OK、上限(low2/med1/high1 @4格)、边界、跨季重置、同季保持 全过")


# ---------- B. 报酬结算（转移支付） ----------
func _verify_reward_math(catalog: Variant) -> void:
	print("--- B. 报酬结算（转移支付） ---")
	var exec: Variant = TASK_EXEC_SCRIPT.new(catalog)
	var s: Variant = _new_session(DEFAULT_SEED)
	if s == null:
		return
	var w: Variant = s.get_world_state_reference()
	var oid: int = int(w.organizations.get_runtime_ids()[0])
	var org: Variant = w.organizations.get_organization(oid)
	org.resources["immortal_rice_units"] = 100
	org.resources.erase("deferred_task_reward_rice")
	var member: Variant = null
	for mid: int in org.member_character_runtime_ids:
		var ch: Variant = w.characters.get_character(mid)
		if ch != null and ch.life_state == &"alive":
			member = ch
			break
	if member == null:
		_failures.append("B: 场景无活成员，无法验证")
		return
	member.cultivation_state.immortal_rice_units = 10
	# 池足：reward=15 全额转账，总量不变
	var task1: Variant = _make_reward_task(w, oid, 15)
	var events1: Array[Dictionary] = exec._evaluate_and_close(w, member, task1)
	if int(member.cultivation_state.immortal_rice_units) != 25:
		_failures.append("B-SUFF: 成员应 +15，实测=%d" % int(member.cultivation_state.immortal_rice_units))
	if int(org.resources.get("immortal_rice_units", 0)) != 85:
		_failures.append("B-SUFF: 池应 100->85，实测=%d" % int(org.resources.get("immortal_rice_units", 0)))
	if int(org.resources.get("deferred_task_reward_rice", 0)) != 0:
		_failures.append("B-SUFF: 池足不应记欠账，实测=%d" % int(org.resources.get("deferred_task_reward_rice", 0)))
	var paid_count := 0
	for e: Dictionary in events1:
		if String(e.get("event_type", "")) == "organization_task_reward_paid":
			paid_count += 1
	if paid_count != 1:
		_failures.append("B-SUFF: 应有 1 条 reward_paid 事件，实测=%d" % paid_count)
	print("B-SUFF: 池100->85 成员10->25 欠账0 paid事件1（总量守恒 85+25=110 同 100+10）")
	# 池不足：reward=15 池仅 5 -> 降发 5 + 欠账 10
	member.cultivation_state.immortal_rice_units = 25
	org.resources["immortal_rice_units"] = 5
	var task2: Variant = _make_reward_task(w, oid, 15)
	var events2: Array[Dictionary] = exec._evaluate_and_close(w, member, task2)
	if int(member.cultivation_state.immortal_rice_units) != 30:
		_failures.append("B-INSUF: 成员应 +5，实测=%d" % int(member.cultivation_state.immortal_rice_units))
	if int(org.resources.get("immortal_rice_units", 0)) != 0:
		_failures.append("B-INSUF: 池应清空，实测=%d" % int(org.resources.get("immortal_rice_units", 0)))
	if int(org.resources.get("deferred_task_reward_rice", 0)) != 10:
		_failures.append("B-INSUF: 欠账应 10，实测=%d" % int(org.resources.get("deferred_task_reward_rice", 0)))
	var deferred_count := 0
	for e: Dictionary in events2:
		if String(e.get("event_type", "")) == "organization_task_reward_deferred":
			deferred_count += 1
	if deferred_count != 1:
		_failures.append("B-INSUF: 应有 1 条 reward_deferred 事件，实测=%d" % deferred_count)
	if int(org.resources.get("immortal_rice_units", 0)) < 0 or int(org.resources.get("deferred_task_reward_rice", 0)) < 0:
		_failures.append("B-INSUF: 出现负数")
	print("B-INSUF: 池5->0 成员25->30 欠账10 deferred事件1（绝不负数）")


func _make_reward_task(w: Variant, oid: int, reward: int) -> Variant:
	var task: Variant = TASK_STATE_SCRIPT.new()
	task.runtime_id = w.allocate_runtime_id()
	task.organization_runtime_id = oid
	task.source_decision_runtime_id = 99999999  # 不存在 -> _evaluate_and_close 跳过 decision 分支
	task.reward_rice = reward
	task.base_merit_value = 20
	task.base_contribution_points = 20
	task.status = &"in_progress"
	task.revision = 1
	return task


# ---------- C. 集成 ----------
func _verify_integration(catalog: Variant) -> void:
	print("--- C. 集成运行 + 配额约束 + 确定性 + 存读档 ---")
	var s1: Variant = _new_session(DEFAULT_SEED)
	if s1 == null:
		return
	if not _run_months(s1, 0):
		_failures.append("C: 集成运行失败")
		return
	var w1: Variant = s1.get_world_state_reference()
	_verify_quota_violations(w1, catalog)
	_verify_reward_running(w1)
	var h1: String = s1.calculate_state_hash()
	print("C: 状态哈希 h1=%s" % h1)
	# 确定性
	s1.reset(DEFAULT_SEED)
	if not _run_months(s1, 0):
		_failures.append("C: 二次运行失败")
		return
	var h2: String = s1.calculate_state_hash()
	if h1 != h2:
		_failures.append("C: 确定性失败 h1=%s h2=%s" % [h1, h2])
	else:
		print("C: 确定性 OK (h1==h2)")
	# 存读档等价
	var tmp := "user://_verify_3c_save.tmp"
	var e1: Array[String] = s1.save_game(tmp)
	if not e1.is_empty():
		_failures.append("C: 存档失败: %s" % " | ".join(e1))
	elif not s1.load_game(tmp).is_empty():
		_failures.append("C: 读档失败")
	else:
		var h3: String = s1.calculate_state_hash()
		if h3 != h2:
			_failures.append("C: 存读档哈希不一致 前=%s 后=%s" % [h2, h3])
		else:
			print("C: 存读档等价 OK (h2==h3=%s)" % h2)
	# 1:1:1 不退化
	var audit: Variant = AUDIT_SCRIPT.new()
	var report: Dictionary = audit.build_report(s1, _month_count(), 40)
	var dist: Dictionary = report.get("metrics", {}).get("global_behavior_distribution", {})
	var cult := 0; var acq := 0; var soc := 0
	for key: Variant in dist.keys():
		var k := String(key)
		var v := int(dist[k])
		if k in CULTIVATION_TYPES: cult += v
		elif k in ACQUIRE_TYPES: acq += v
		elif k in SOCIAL_TYPES: soc += v
	print("C-1:1:1 (months=%d): cult=%d acq=%d soc=%d" % [_month_count(), cult, acq, soc])
	if cult <= 0 or acq <= 0 or soc <= 0:
		_failures.append("C: 1:1:1 退化（某柱为0）")


func _verify_quota_violations(world: Variant, catalog: Variant) -> void:
	# 从事件重建每宗门每季度 published 数；验证：各季发布数≤当前总上限（领地只增不减→历史上限≤当前上限）、
	# 当前季事件重建 == 状态 usage、当前季各档 usage ≤ 各档上限。
	var published_by_org: Dictionary = {}  # org_id -> {quarter -> count}
	var current_quarter := int(world.flow_state.month_index / 3)
	for e: Dictionary in world.event_store.to_canonical_array():
		if String(e.get("event_type", "")) != "organization_task_published":
			continue
		var payload: Dictionary = e.get("structured_payload", {})
		var oid := int(payload.get("organization_runtime_id", 0))
		var month := int(payload.get("month_index", 0))
		if oid <= 0:
			continue
		if not published_by_org.has(oid):
			published_by_org[oid] = {}
		var quarter := month / 3
		var qmap: Dictionary = published_by_org[oid]
		qmap[quarter] = int(qmap.get(quarter, 0)) + 1
	for oid: Variant in world.organizations.get_runtime_ids():
		var org: Variant = world.organizations.get_organization(int(oid))
		var qmap: Dictionary = published_by_org.get(int(oid), {})
		if qmap.is_empty():
			continue
		var cells: int = org.territory_cell_runtime_ids.size()
		var total_cap := 0
		for tier: Variant in ["low", "medium", "high"]:
			total_cap += (cells * _permille_for_tier(catalog, String(tier)) + 999) / 1000
		# 各季发布数 ≤ 当前总上限（宽松但有效：无配额则历史季可远超）
		for q: Variant in qmap.keys():
			var count: int = int(qmap[q])
			if count > total_cap:
				_failures.append("C: 宗门%d 第%d季发布%d 超总上限%d" % [int(oid), int(q), count, total_cap])
		# 当前季各档 usage ≤ 各档上限（发布时检查，存读档后不应超发）
		for tier: Variant in org.task_quota_usage.keys():
			var used: int = int(org.task_quota_usage[tier])
			var cap: int = (cells * _permille_for_tier(catalog, String(tier)) + 999) / 1000
			if used > cap:
				_failures.append("C: 宗门%d %s 已用%d 超上限%d" % [int(oid), String(tier), used, cap])
		# 当前季事件重建 == 状态 usage 总和（计数一致，跨季不串）
		var current_published: int = int(qmap.get(current_quarter, 0))
		var current_usage := 0
		for tier_key: Variant in org.task_quota_usage.keys():
			current_usage += int(org.task_quota_usage[tier_key])
		if current_published != current_usage:
			_failures.append("C: 宗门%d 当前季事件=%d 状态usage=%d（计数/跨季不一致）" % [int(oid), current_published, current_usage])
	print("C-配额: 各季发布数≤上限、当前季事件==状态usage、各档未超发")


func _permille_for_tier(catalog: Variant, tier: String) -> int:
	for row: Dictionary in catalog.get_csv_rows(&"organization_task_quotas"):
		if String(row["quota_tier"]) == tier:
			return int(row["quota_per_cell_permille"])
	return 0


func _verify_reward_running(world: Variant) -> void:
	var paid := 0
	var deferred := 0
	for e: Dictionary in world.event_store.to_canonical_array():
		var et := String(e.get("event_type", ""))
		if et == "organization_task_reward_paid":
			paid += 1
		elif et == "organization_task_reward_deferred":
			deferred += 1
	if paid <= 0:
		_failures.append("C: 运行中无 reward_paid 事件（任务报酬未点火）")
	print("C-报酬: reward_paid=%d reward_deferred=%d" % [paid, deferred])
	for oid: Variant in world.organizations.get_runtime_ids():
		var org: Variant = world.organizations.get_organization(int(oid))
		if int(org.resources.get("immortal_rice_units", 0)) < 0 or int(org.resources.get("deferred_task_reward_rice", 0)) < 0:
			_failures.append("C: 宗门%d 池或任务欠账出现负数" % int(oid))
	for cid: Variant in world.characters.get_runtime_ids():
		var c: Variant = world.characters.get_character(int(cid))
		if c != null and c.life_state == &"alive" and int(c.cultivation_state.immortal_rice_units) < 0:
			_failures.append("C: 角色%d 仙稻变负" % int(cid))


func _finish(ok: bool) -> void:
	quit(0 if ok else 1)
