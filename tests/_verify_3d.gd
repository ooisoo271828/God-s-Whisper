extends SceneTree

# 批次3 / 3D 扩地费用完整审计验证（临时，未跟踪）。
# 覆盖不变式：
#  A. 履行前置足额校验：池不足 -> 任务失败(territory_rice_pool_insufficient)、不 claim、不扣款；
#     池足 -> 扩地成功 claim、territory_claimed 事件带 expansion_rice。
#  B. fulfill_decision 严格扣款：池足扣 500 + 预留 consumed；池不足返回错误、不扣、预留保留（双保险）。
#  C. 释放语义：取消决议 -> rice_amount 预留 released、池不变（软预留从不冻结）。
#  D. 集成 62 月：建设财年指标（扩地次数/建设费总额=次数×500 一致性）、确定性、存读档、1:1:1 不退化。
const TASK_EXEC_SCRIPT := preload("res://src/sim/organizations/organization_task_execution_service.gd")
const DECISION_SERVICE_SCRIPT := preload("res://src/sim/organizations/organization_decision_service.gd")
const TASK_STATE_SCRIPT := preload("res://src/sim/state/organizations/organization_task_state.gd")
const SLOT_SCRIPT := preload("res://src/sim/state/organizations/organization_task_participant_slot_state.gd")
const DECISION_STATE_SCRIPT := preload("res://src/sim/state/organizations/organization_decision_state.gd")
const RESERVATION_STATE_SCRIPT := preload("res://src/sim/state/organizations/organization_reservation_state.gd")
const COMMITMENT_SCRIPT := preload("res://src/sim/state/characters/character_organization_task_commitment_state.gd")
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const AUDIT_SCRIPT := preload("res://src/sim/vibrancy/vibrancy_audit_service.gd")
const HEALTH_AUDIT_SCRIPT := preload("res://src/sim/diagnostics/simulation_health_audit_service.gd")

const DEFAULT_SEED: int = 271828
const TARGET_YEARS: int = 5
const EXPANSION_COST: int = 500

const CULTIVATION_TYPES: Array[String] = ["cultivate", "study_technique", "recover"]
const ACQUIRE_TYPES: Array[String] = ["gather_resource", "move_resource", "move_explore", "attempt_challenge", "move_hunt", "wilderness_challenge"]
const SOCIAL_TYPES: Array[String] = ["socialize", "mentor", "information", "organization_management", "organization_task_pickup", "organization_task_deliver"]

var _failures: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	print("==== 批次3 3D 扩地费用审计验证开始 ====")
	var catalog: Variant = _load_catalog()
	if catalog == null:
		_finish(false)
		return
	_verify_upfront_check(catalog)
	_verify_fulfill_strict(catalog)
	_verify_release_semantics(catalog)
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


# ---------- A. 履行前置足额校验 ----------
func _verify_upfront_check(catalog: Variant) -> void:
	print("--- A. 履行前置足额校验 ---")
	var exec: Variant = TASK_EXEC_SCRIPT.new(catalog)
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
	var cell: Variant = _find_unowned_cell(w)
	if member == null or cell == null:
		_failures.append("A: 缺活成员或无未占领格，无法验证")
		return
	var target_location: int = int(cell.storage_location_runtime_id)
	# 场景一：池不足 -> 履行失败，不 claim 不扣款
	org.resources["immortal_rice_units"] = 100
	var setup1: Dictionary = _make_delivery_scene(w, org, member, cell, target_location)
	var r1: Dictionary = exec._complete_delivery(w, member, setup1["task"], setup1["commitment"])
	if bool(r1.get("succeeded", false)) or String(r1.get("result_code", "")) != "territory_rice_pool_insufficient":
		_failures.append("A-INSUF: 池不足应失败(territory_rice_pool_insufficient)，实测 succeeded=%s code=%s" % [str(r1.get("succeeded")), str(r1.get("result_code"))])
	elif int(w.map_state.get_cell(int(cell.runtime_id)).owner_organization_runtime_id) != 0:
		_failures.append("A-INSUF: 池不足不应 claim 领地")
	elif int(org.resources.get("immortal_rice_units", 0)) != 100:
		_failures.append("A-INSUF: 池不足不应扣款（池=%d）" % int(org.resources.get("immortal_rice_units", 0)))
	print("A-INSUF: 池100 -> 任务失败、未 claim、池不变 100")
	# 场景二：池足 -> 履行成功 claim（扣款由 fulfill 单测覆盖，这里验证 claim + 事件）
	org.resources["immortal_rice_units"] = 800
	var setup2: Dictionary = _make_delivery_scene(w, org, member, cell, target_location)
	var r2: Dictionary = exec._complete_delivery(w, member, setup2["task"], setup2["commitment"])
	if not bool(r2.get("succeeded", false)):
		_failures.append("A-SUFF: 池足应成功，实测 code=%s" % str(r2.get("result_code")))
	elif int(w.map_state.get_cell(int(cell.runtime_id)).owner_organization_runtime_id) != oid:
		_failures.append("A-SUFF: 池足应 claim 领地")
	else:
		var found_event := false
		for e: Dictionary in r2.get("event_specs", []):
			if String(e.get("event_type", "")) == "territory_claimed":
				found_event = true
				if int(e.get("payload", {}).get("expansion_rice", 0)) != EXPANSION_COST:
					_failures.append("A-SUFF: territory_claimed 事件 expansion_rice 应为 %d，实测 %d" % [EXPANSION_COST, int(e.get("payload", {}).get("expansion_rice", 0))])
		if not found_event:
			_failures.append("A-SUFF: 成功履行缺少 territory_claimed 事件")
	print("A-SUFF: 池800 -> claim 成功、territory_claimed 事件 expansion_rice=500")


func _make_delivery_scene(w: Variant, org: Variant, member: Variant, cell: Variant, target_location: int) -> Dictionary:
	# 拿一个 item 作为"阵基"，标记为成员持有且位于目标地点
	var item: Variant = null
	for it: Variant in w.items.get_items_at_location(int(org.base_location_runtime_id)):
		item = it
		break
	if item == null:
		for it: Variant in w.items.to_canonical_array():
			item = it
			break
	item.owner_character_runtime_id = member.runtime_id
	item.location_runtime_id = target_location
	member.location_runtime_id = target_location
	# rice_amount 预留（active）
	var reservation: Variant = RESERVATION_STATE_SCRIPT.new()
	reservation.runtime_id = w.allocate_runtime_id()
	reservation.organization_runtime_id = org.runtime_id
	reservation.decision_runtime_id = 99999999
	reservation.reservation_kind = &"rice_amount"
	reservation.reservation_key = "rice:%d:test:%d" % [org.runtime_id, reservation.runtime_id]
	reservation.subject_kind = &"organization"
	reservation.subject_runtime_id = org.runtime_id
	reservation.amount = EXPANSION_COST
	reservation.status = &"active"
	reservation.period_start_sim_tick = w.absolute_sim_tick
	reservation.period_end_sim_tick = w.absolute_sim_tick + 1440 * 30 * 24
	w.organizations.add_reservation(org.runtime_id, reservation)
	# 任务
	var task: Variant = TASK_STATE_SCRIPT.new()
	task.runtime_id = w.allocate_runtime_id()
	task.organization_runtime_id = org.runtime_id
	task.source_decision_runtime_id = 99999999  # 不存在 -> _evaluate_and_close 跳过 fulfill（扣款单测）
	task.template_id = &"establish_unowned_territory"
	task.task_type = &"territory_establishment"
	task.publication_mode = &"assigned"
	task.task_scope = &"single"
	task.publisher_character_runtime_id = org.manager_character_runtime_id
	task.publisher_appointment_runtime_id = 1
	task.permission_basis_ids.assign([&"publish_tasks"])
	task.objective_code = &"deliver_core_and_establish_territory"
	task.target_item_runtime_id = int(item.runtime_id)
	task.source_location_runtime_id = target_location
	task.target_location_runtime_id = target_location
	task.target_cell_runtime_id = int(cell.runtime_id)
	task.authorized_reservation_runtime_ids.assign([reservation.runtime_id])
	task.required_slot_count = 1
	task.base_merit_value = 30
	task.base_contribution_points = 30
	task.outcome_rule_id = &"territory_claimed_after_core_delivery"
	task.responsibility_rule_id = &"responsibility_by_observable_breach"
	task.created_sim_tick = w.absolute_sim_tick
	task.published_sim_tick = w.absolute_sim_tick
	task.delivered_sim_tick = w.absolute_sim_tick
	task.deadline_sim_tick = w.absolute_sim_tick + 1440 * 30 * 24
	task.status = &"in_progress"
	task.revision = 1
	var slot: Variant = SLOT_SCRIPT.new()
	slot.runtime_id = w.allocate_runtime_id()
	slot.organization_runtime_id = org.runtime_id
	slot.task_runtime_id = task.runtime_id
	slot.role_id = &"founder"
	slot.publication_mode = &"assigned"
	slot.assigned_character_runtime_id = member.runtime_id
	slot.eligible_character_runtime_ids.assign([member.runtime_id])
	slot.delivered_character_runtime_ids.assign([member.runtime_id])
	slot.status = &"claimed"
	task.participant_slot_runtime_ids.assign([slot.runtime_id])
	w.organizations.add_task(org.runtime_id, task)
	w.organizations.add_task_slot(org.runtime_id, slot)
	# commitment
	var commitment: Variant = COMMITMENT_SCRIPT.new()
	commitment.runtime_id = w.allocate_runtime_id()
	commitment.organization_task_runtime_id = task.runtime_id
	commitment.participant_slot_runtime_id = slot.runtime_id
	commitment.character_runtime_id = member.runtime_id
	commitment.response = &"accepted"
	commitment.execution_stance = &"best_effort"
	commitment.stage = &"deliver"
	commitment.status = &"active"
	member.decision_state.organization_task_commitments.append(commitment)
	return {"commitment": commitment, "task": task}


func _find_unowned_cell(w: Variant) -> Variant:
	for cell_data: Dictionary in w.map_state.to_canonical_dict()["cells"]:
		if int(cell_data["owner_organization_runtime_id"]) == 0:
			return w.map_state.get_cell(int(cell_data["runtime_id"]))
	return null


# ---------- B. fulfill_decision 严格扣款 ----------
func _verify_fulfill_strict(catalog: Variant) -> void:
	print("--- B. fulfill_decision 严格扣款 ---")
	var decisions: Variant = DECISION_SERVICE_SCRIPT.new(catalog)
	var s: Variant = _new_session(DEFAULT_SEED)
	if s == null:
		return
	var w: Variant = s.get_world_state_reference()
	var oid: int = int(w.organizations.get_runtime_ids()[0])
	var org: Variant = w.organizations.get_organization(oid)
	# 池足：扣 500 + 预留 consumed
	org.resources["immortal_rice_units"] = 600
	var d1: Variant = _make_active_decision(w, org)
	var e1: Array[String] = decisions.fulfill_decision(w, int(d1.runtime_id))
	if not e1.is_empty():
		_failures.append("B-SUFF: 池足 fulfill 不应报错: %s" % " | ".join(e1))
	elif int(org.resources.get("immortal_rice_units", 0)) != 100:
		_failures.append("B-SUFF: 池应 600->100，实测 %d" % int(org.resources.get("immortal_rice_units", 0)))
	else:
		var rice_consumed := 0
		for rid: int in d1.reservation_runtime_ids:
			var r: Variant = w.organizations.get_reservation(rid)
			if r != null and r.reservation_kind == &"rice_amount" and String(r.status) == "consumed":
				rice_consumed += 1
		if rice_consumed != 1:
			_failures.append("B-SUFF: rice_amount 预留应 consumed，实测 %d 条" % rice_consumed)
	print("B-SUFF: 池600 -> 扣500 剩100、预留 consumed")
	# 池不足：返回错误、不扣、预留保留
	org.resources["immortal_rice_units"] = 200
	var d2: Variant = _make_active_decision(w, org)
	var e2: Array[String] = decisions.fulfill_decision(w, int(d2.runtime_id))
	if e2.is_empty():
		_failures.append("B-INSUF: 池不足 fulfill 应报错")
	elif int(org.resources.get("immortal_rice_units", 0)) != 200:
		_failures.append("B-INSUF: 池不足不应扣款（池=%d）" % int(org.resources.get("immortal_rice_units", 0)))
	elif String(d2.status) == "fulfilled":
		_failures.append("B-INSUF: 池不足决议不应 fulfilled")
	print("B-INSUF: 池200 -> 报错、不扣款、决议未 fulfilled")


func _make_active_decision(w: Variant, org: Variant) -> Variant:
	var decision: Variant = DECISION_STATE_SCRIPT.new()
	decision.runtime_id = w.allocate_runtime_id()
	decision.organization_runtime_id = org.runtime_id
	decision.source_issue_runtime_id = w.allocate_runtime_id()
	decision.decision_type = &"establish_territory"
	decision.candidate_id = &"approve_territory_establishment"
	decision.reason_code = &"test_expansion"
	decision.proposer_character_runtime_id = org.manager_character_runtime_id
	decision.proposer_appointment_runtime_id = 1
	decision.approver_character_runtime_id = org.manager_character_runtime_id
	decision.approver_appointment_runtime_id = 1
	decision.permission_basis_ids.assign([&"approve_budget", &"form_decisions", &"reserve_items"])
	decision.budget_amount = 0
	decision.management_workload = 2880
	decision.status = &"active"
	decision.created_sim_tick = w.absolute_sim_tick
	decision.deadline_sim_tick = w.absolute_sim_tick + 1440 * 30 * 24
	decision.management_job_runtime_id = w.allocate_runtime_id()
	decision.revision = 1
	# 决议 validate 要求恰好 4 类预留（人物/物品/仙稻/管理时间）
	var kinds: Array[StringName] = [&"character_slot", &"item_exclusive", &"rice_amount", &"management_time"]
	var subj_kinds: Array[StringName] = [&"character", &"item", &"organization", &"character"]
	var subjects: Array[int] = [org.manager_character_runtime_id, 1, org.runtime_id, org.manager_character_runtime_id]
	var amounts: Array[int] = [1, 1, EXPANSION_COST, 2880]
	var reservation_ids: Array[int] = []
	for i: int in range(4):
		var r: Variant = RESERVATION_STATE_SCRIPT.new()
		r.runtime_id = w.allocate_runtime_id()
		r.organization_runtime_id = org.runtime_id
		r.decision_runtime_id = decision.runtime_id
		r.reservation_kind = kinds[i]
		r.reservation_key = "t3d:%d:%d:%s" % [org.runtime_id, r.runtime_id, String(kinds[i])]
		r.subject_kind = subj_kinds[i]
		r.subject_runtime_id = subjects[i]
		r.amount = amounts[i]
		r.status = &"active"
		r.period_start_sim_tick = w.absolute_sim_tick
		r.period_end_sim_tick = decision.deadline_sim_tick
		w.organizations.add_reservation(org.runtime_id, r)
		reservation_ids.append(r.runtime_id)
	decision.reservation_runtime_ids.assign(reservation_ids)
	w.organizations.add_decision(org.runtime_id, decision)
	return decision


# ---------- C. 释放语义 ----------
func _verify_release_semantics(catalog: Variant) -> void:
	print("--- C. 释放语义（取消决议） ---")
	var decisions: Variant = DECISION_SERVICE_SCRIPT.new(catalog)
	var s: Variant = _new_session(DEFAULT_SEED)
	if s == null:
		return
	var w: Variant = s.get_world_state_reference()
	var oid: int = int(w.organizations.get_runtime_ids()[0])
	var org: Variant = w.organizations.get_organization(oid)
	org.resources["immortal_rice_units"] = 600
	var d: Variant = _make_active_decision(w, org)
	var pool_before: int = int(org.resources.get("immortal_rice_units", 0))
	var e: Array[String] = decisions.cancel_decision(w, int(d.runtime_id), &"manager_withdrew")
	if not e.is_empty():
		_failures.append("C: 取消决议报错: %s" % " | ".join(e))
	elif int(org.resources.get("immortal_rice_units", 0)) != pool_before:
		_failures.append("C: 取消不应扣款（池 %d -> %d）" % [pool_before, int(org.resources.get("immortal_rice_units", 0))])
	else:
		var rice_released := 0
		for rid: int in d.reservation_runtime_ids:
			var r: Variant = w.organizations.get_reservation(rid)
			if r != null and r.reservation_kind == &"rice_amount" and String(r.status) == "released":
				rice_released += 1
		if rice_released != 1:
			_failures.append("C: rice_amount 预留应 released，实测 %d 条" % rice_released)
	print("C: 取消 -> 预留 released、池 600 不变（软预留从不冻结）")


# ---------- D. 集成 ----------
func _verify_integration(catalog: Variant) -> void:
	print("--- D. 集成 62 月 + 建设财年指标 ---")
	var s1: Variant = _new_session(DEFAULT_SEED)
	if s1 == null:
		return
	if not _run_months(s1, 0):
		_failures.append("D: 集成运行失败")
		return
	var w1: Variant = s1.get_world_state_reference()
	_verify_expansion_metrics(s1, w1)
	var h1: String = s1.calculate_state_hash()
	print("D: 状态哈希 h1=%s" % h1)
	s1.reset(DEFAULT_SEED)
	if not _run_months(s1, 0):
		_failures.append("D: 二次运行失败")
		return
	var h2: String = s1.calculate_state_hash()
	if h1 != h2:
		_failures.append("D: 确定性失败 h1=%s h2=%s" % [h1, h2])
	else:
		print("D: 确定性 OK (h1==h2)")
	var tmp := "user://_verify_3d_save.tmp"
	var e1: Array[String] = s1.save_game(tmp)
	if not e1.is_empty():
		_failures.append("D: 存档失败: %s" % " | ".join(e1))
	elif not s1.load_game(tmp).is_empty():
		_failures.append("D: 读档失败")
	else:
		var h3: String = s1.calculate_state_hash()
		if h3 != h2:
			_failures.append("D: 存读档哈希不一致 前=%s 后=%s" % [h2, h3])
		else:
			print("D: 存读档等价 OK (h2==h3=%s)" % h2)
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
	print("D-1:1:1 (months=%d): cult=%d acq=%d soc=%d" % [_month_count(), cult, acq, soc])
	if cult <= 0 or acq <= 0 or soc <= 0:
		_failures.append("D: 1:1:1 退化（某柱为0）")


func _verify_expansion_metrics(session: Variant, world: Variant) -> void:
	var audit: Variant = HEALTH_AUDIT_SCRIPT.new()
	var report: Dictionary = audit.build_report(session, _month_count())
	var metrics: Dictionary = report.get("metrics", {})
	var count: int = int(metrics.get("territory_expansion_event_count", 0))
	var total: int = int(metrics.get("territory_expansion_rice_total", 0))
	print("D-建设: 扩地 %d 次，建设费合计 %d" % [count, total])
	# 调试：直接数 store 里的 territory_claimed 事件
	var raw_count := 0
	var raw_rice := 0
	for ev: Dictionary in world.event_store.to_canonical_array():
		if String(ev.get("event_type", "")) != "territory_claimed":
			continue
		raw_count += 1
		raw_rice += int(ev.get("structured_payload", {}).get("expansion_rice", 0))
	print("D-DEBUG: store 直读 territory_claimed=%d rice=%d（审计=%d/%d）" % [raw_count, raw_rice, count, total])
	if raw_count > 0 and (count != raw_count or total != raw_rice):
		_failures.append("D: 建设财年审计与事件不一致（审计 %d/%d vs 直读 %d/%d）" % [count, total, raw_count, raw_rice])
	if count > 0 and total != count * EXPANSION_COST:
		_failures.append("D: 建设费总额=%d 应=次数×500=%d" % [total, count * EXPANSION_COST])
	for oid: Variant in world.organizations.get_runtime_ids():
		var org: Variant = world.organizations.get_organization(int(oid))
		if int(org.resources.get("immortal_rice_units", 0)) < 0:
			_failures.append("D: 宗门%d 池为负" % int(oid))


func _finish(ok: bool) -> void:
	quit(0 if ok else 1)
