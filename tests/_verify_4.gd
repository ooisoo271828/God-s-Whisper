extends SceneTree

# 批次4 4A-4E 验证（T1 敏捷：一条主路径 + 一条拒绝路径 + 聚合；集成短窗口 24 月）
# 主路径：任务完成发行点券 -> 组织库存上架 -> 成员点券购买 -> 点券销毁/物品转移
# 拒绝路径：余额不足购买失败，不扣券不获物
const TASK_EXEC_SCRIPT := preload("res://src/sim/organizations/organization_task_execution_service.gd")
const TASK_STATE_SCRIPT := preload("res://src/sim/state/organizations/organization_task_state.gd")
const SHOP_SERVICE_SCRIPT := preload("res://src/sim/economy/organization_shop_service.gd")
const ITEM_STATE_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const HEALTH_AUDIT_SCRIPT := preload("res://src/sim/diagnostics/simulation_health_audit_service.gd")
const VIBRANCY_AUDIT_SCRIPT := preload("res://src/sim/vibrancy/vibrancy_audit_service.gd")

const DEFAULT_SEED: int = 271828
const SHORT_MONTHS: int = 24

var _failures: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	print("==== 批次4 商店点券验证开始 ====")
	var catalog: Variant = _load_catalog()
	if catalog == null:
		_finish(false)
		return
	_verify_token_issue(catalog)
	_verify_shop_purchase(catalog)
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


# ---------- A. 任务点券发行（4A） ----------
func _verify_token_issue(catalog: Variant) -> void:
	print("--- A. 任务完成发行点券 ---")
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
	if member == null:
		_failures.append("A: 无活成员")
		return
	var task: Variant = TASK_STATE_SCRIPT.new()
	task.runtime_id = w.allocate_runtime_id()
	task.organization_runtime_id = oid
	task.source_decision_runtime_id = 99999999
	task.reward_rice = 15
	task.token_reward = 5
	task.base_merit_value = 20
	task.base_contribution_points = 20
	task.status = &"in_progress"
	task.revision = 1
	var events: Array[Dictionary] = exec._evaluate_and_close(w, member, task)
	var found := false
	for e: Dictionary in events:
		if String(e.get("event_type", "")) == "organization_task_token_issued":
			found = true
			if int(e.get("payload", {}).get("token_amount", 0)) != 5:
				_failures.append("A: token_amount 应为 5")
	if not found:
		_failures.append("A: 缺少 organization_task_token_issued 事件")
	if int(member.cultivation_state.token_units) != 5:
		_failures.append("A: 任务完成余额应 +5，实测 %d" % int(member.cultivation_state.token_units))
	print("A: 任务完成发行点券 5 -> 余额 5、token_issued 事件 OK")


# ---------- B. 商店上架与购买（4B/4C/4D） ----------
func _verify_shop_purchase(catalog: Variant) -> void:
	print("--- B. 商店上架-购买-销毁 + 余额不足拒绝 ---")
	var shop: Variant = SHOP_SERVICE_SCRIPT.new(catalog)
	var serrs: Array = shop.get_errors()
	if not serrs.is_empty():
		_failures.append("B: 商店服务错误: %s" % " | ".join(serrs))
		return
	var s: Variant = _new_session(DEFAULT_SEED)
	if s == null:
		return
	var w: Variant = s.get_world_state_reference()
	var oid: int = int(w.organizations.get_runtime_ids()[0])
	var org: Variant = w.organizations.get_organization(oid)
	var members: Array[int] = []
	for mid: int in org.member_character_runtime_ids:
		var ch: Variant = w.characters.get_character(mid)
		if ch != null and ch.life_state == &"alive":
			members.append(mid)
	if members.size() < 2:
		_failures.append("B: 需至少 2 名活成员")
		return
	# 组织库存：灵石（可售 5 token）
	var item1: Variant = _make_inventory_item(w, oid, int(org.base_location_runtime_id), 3)
	if item1 == null:
		_failures.append("B: 库存物品构造失败")
		return
	var list1: Dictionary = shop.list_organization_items(w, org)
	var created1: Array = list1.get("created_listing_ids", [])
	if created1.is_empty():
		_failures.append("B: 上架未创建条目")
		return
	var listing1: Variant = w.organizations.get_shop_listing(int(created1[0]))
	if listing1 == null or int(listing1.token_price) != 5:
		_failures.append("B: 条目或定价错误（灵石应 5 token）")
	if int(item1.reserved_trade_runtime_id) != int(created1[0]):
		_failures.append("B: 上架未预留物品")
	# 主路径：买家余额 10 -> 购 5 token 灵石
	var buyer: Variant = w.characters.get_character(members[0])
	buyer.cultivation_state.token_units = 10
	var pr: Dictionary = shop.purchase(w, org, int(created1[0]), int(members[0]))
	if not bool(pr.get("accepted", false)):
		_failures.append("B: 购买失败: %s" % str(pr.get("reason_code")))
	elif int(buyer.cultivation_state.token_units) != 5:
		_failures.append("B: 购买后余额应 5，实测 %d" % int(buyer.cultivation_state.token_units))
	elif int(item1.owner_character_runtime_id) != int(members[0]):
		_failures.append("B: 物品未转移给买家")
	elif String(listing1.status) != "completed":
		_failures.append("B: 条目未 completed")
	# 拒绝路径：另一成员余额不足（2 < 5）-> 失败不扣券
	var item2: Variant = _make_inventory_item(w, oid, int(org.base_location_runtime_id), 1)
	var list2: Dictionary = shop.list_organization_items(w, org)
	var created2: Array = list2.get("created_listing_ids", [])
	if created2.is_empty():
		_failures.append("B: 第二件上架失败")
		return
	var poor: Variant = w.characters.get_character(members[1])
	poor.cultivation_state.token_units = 2
	var rj: Dictionary = shop.purchase(w, org, int(created2[0]), int(members[1]))
	if bool(rj.get("accepted", false)):
		_failures.append("B: 余额不足应拒绝")
	elif int(poor.cultivation_state.token_units) != 2:
		_failures.append("B: 拒绝路径不应扣券（余额=%d）" % int(poor.cultivation_state.token_units))
	elif int(item2.reserved_trade_runtime_id) != int(created2[0]):
		_failures.append("B: 拒绝路径物品预留应保留")
	print("B: 上架-预留-购买-销毁-转移 OK；余额不足拒绝不扣券 OK")


func _make_inventory_item(w: Variant, oid: int, base_location: int, quantity: int) -> Variant:
	var item: Variant = ITEM_STATE_SCRIPT.new()
	item.runtime_id = w.allocate_runtime_id()
	item.definition_id = &"item_spirit_stone"
	item.quantity = quantity
	item.is_stackable = true
	item.max_stack = 1000000
	item.claimant_kind = &"organization"
	item.claimant_runtime_id = oid
	item.location_runtime_id = base_location
	item.created_sim_tick = w.absolute_sim_tick
	return item if w.items.add(item) else null


# ---------- C. 集成短窗口 ----------
func _verify_integration(catalog: Variant) -> void:
	print("--- C. 集成 %d 月（对账/确定性/存读档/1:1:1） ---" % SHORT_MONTHS)
	var s1: Variant = _new_session(DEFAULT_SEED)
	if s1 == null:
		return
	if not _run_months(s1, SHORT_MONTHS):
		_failures.append("C: 集成运行失败")
		return
	var h1: String = s1.calculate_state_hash()
	print("C: h1=%s" % h1)
	# 点券对账（health audit 内部断言发行=回笼+流通，这里读指标）
	var audit: Variant = HEALTH_AUDIT_SCRIPT.new()
	var report: Dictionary = audit.build_report(s1, SHORT_MONTHS)
	var metrics: Dictionary = report.get("metrics", {})
	var issued: int = int(metrics.get("token_issued_total", 0))
	var redeemed: int = int(metrics.get("token_redeemed_total", 0))
	var circulating: int = int(metrics.get("token_circulating_total", 0))
	var listings: int = int(metrics.get("shop_active_listing_count", 0))
	print("C-点券: 发行 %d / 回笼 %d / 流通 %d / 活动条目 %d" % [issued, redeemed, circulating, listings])
	if issued != redeemed + circulating:
		_failures.append("C: 点券对账不平 发行=%d 回笼=%d 流通=%d" % [issued, redeemed, circulating])
	if not (report.get("failures", []) as Array).is_empty():
		_failures.append("C: 健康审计失败: %s" % str(report.get("failures")))
	# 确定性
	s1.reset(DEFAULT_SEED)
	if not _run_months(s1, SHORT_MONTHS):
		_failures.append("C: 二次运行失败")
		return
	var h2: String = s1.calculate_state_hash()
	if h1 != h2:
		_failures.append("C: 确定性失败 h1=%s h2=%s" % [h1, h2])
	else:
		print("C: 确定性 OK")
	# 存读档等价
	var tmp := "user://_verify_4_save.tmp"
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
			print("C: 存读档等价 OK")
	# 1:1:1 不退化
	var vaudit: Variant = VIBRANCY_AUDIT_SCRIPT.new()
	var vreport: Dictionary = vaudit.build_report(s1, SHORT_MONTHS, 40)
	var dist: Dictionary = vreport.get("metrics", {}).get("global_behavior_distribution", {})
	var cult := 0; var acq := 0; var soc := 0
	for key: Variant in dist.keys():
		var k := String(key)
		var v := int(dist[k])
		if k in ["cultivate", "study_technique", "recover"]: cult += v
		elif k in ["gather_resource", "move_resource", "move_explore", "attempt_challenge", "move_hunt", "wilderness_challenge"]: acq += v
		elif k in ["socialize", "mentor", "information", "organization_management", "organization_task_pickup", "organization_task_deliver"]: soc += v
	print("C-1:1:1 (%d月): cult=%d acq=%d soc=%d" % [SHORT_MONTHS, cult, acq, soc])
	if cult <= 0 or acq <= 0 or soc <= 0:
		_failures.append("C: 1:1:1 退化（某柱为0）")


func _finish(ok: bool) -> void:
	quit(0 if ok else 1)
