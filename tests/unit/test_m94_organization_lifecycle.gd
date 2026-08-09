extends RefCounted

## #94 T1：宗门覆灭链路聚焦验证（一条主路径 + 关键拒绝路径 + 散修立宗反塌空 + 存档往返）。
## 主路径：构造一个被抽干成员的宗门 → 生命周期推进 → 覆灭事件 + 墓碑不变量 + 宗产化无主。
## 拒绝路径：健康宗门（成员与掌门均在世）不应被覆灭或误判濒危。
## 反塌空：活跃宗门跌破下限时，持功法书的高境界散修应能在无主格立宗。
## 存档：覆灭/活跃等生命周期字段经 create_envelope → restore_from_envelope 后保持一致。

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const LIFECYCLE_SCRIPT := preload("res://src/sim/organizations/organization_lifecycle_service.gd")
const SAVE_SERVICE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")
const DEATH_SCRIPT := preload("res://src/sim/characters/character_death_service.gd")
const ORGANIZATION_SCRIPT := preload("res://src/sim/state/organizations/organization_state.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const MINUTES_PER_STANDARD_MONTH: int = 30 * 1440


func run() -> Array[String]:
	var failures: Array[String] = []
	var context := _new_world_context(failures)
	if context.is_empty():
		return failures
	var world: WorldState = context["world"]
	var catalog: ConfigCatalog = context["catalog"]
	var lifecycle: RefCounted = LIFECYCLE_SCRIPT.new(catalog)
	_expect_true(failures, lifecycle.get_errors().is_empty(), "宗门生命周期服务应能正常载入境界定义，无校验错误。")

	_test_dissolve_main_path(failures, world, lifecycle)
	# 拒绝路径与主路径同一次 process_month 内完成：健康宗门应保持 active。
	_test_healthy_org_rejection(failures, world)
	_test_lifecycle_save_restore(failures)
	_test_wanderer_founding(failures, catalog)
	return failures


## 主路径：抽干 taiheng 全部成员并挂一件宗产 → 进程推进 → 覆灭 + 墓碑 + 宗产无主。
func _test_dissolve_main_path(failures: Array[String], world: WorldState, lifecycle: RefCounted) -> void:
	var taiheng: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	if taiheng == null:
		failures.append("M94 主路径缺少 organization_taiheng。")
		return
	var territory_before: int = taiheng.territory_cell_runtime_ids.size()
	_expect_true(failures, territory_before > 0, "覆灭前 taiheng 应至少拥有一格领地，以便验证领地释放。")

	# 挂一件由 taiheng 持有的宗产（功法书），验证覆灭后化为无主。
	var owned_item := ITEM_SCRIPT.new()
	owned_item.runtime_id = world.allocate_runtime_id()
	owned_item.definition_id = &"item_test_manual"
	owned_item.location_runtime_id = taiheng.base_location_runtime_id
	owned_item.container_item_runtime_id = 0
	owned_item.claimant_kind = &"organization"
	owned_item.claimant_runtime_id = taiheng.runtime_id
	owned_item.content_chapter_ids = [&"chapter_test_94"]
	world.items.add(owned_item)

	# 抽干成员：正式结算死亡（走 settle_death，保证死亡完整结算，可被存档校验接受）。
	for member_runtime_id: int in taiheng.member_character_runtime_ids.duplicate():
		_kill(world, member_runtime_id, failures)

	var result: Dictionary = lifecycle.process_month(world)
	_expect_true(failures, result.get("errors", []).is_empty(), "覆灭主路径不应产生运行期错误。")

	# 覆灭事件应出现。
	var dissolved_event: Dictionary = {}
	for spec: Dictionary in result.get("event_specs", []):
		if String(spec["event_type"]) == "organization_dissolved" and int(spec["payload"].get("organization_runtime_id", -1)) == taiheng.runtime_id:
			dissolved_event = spec
	_expect_true(failures, not dissolved_event.is_empty(), "应产出 organization_dissolved 事件。")
	if not dissolved_event.is_empty():
		_expect_equal(failures, String(dissolved_event["payload"].get("dissolve_reason_code", "")), "no_surviving_members", "全员身故应记为 no_surviving_members。")

	# 墓碑不变量。
	_expect_true(failures, taiheng.is_dissolved(), "覆灭后 taiheng 应处于 dissolved 状态。")
	_expect_true(failures, taiheng.member_character_runtime_ids.is_empty(), "覆灭后成员列表应清空。")
	_expect_true(failures, taiheng.territory_cell_runtime_ids.is_empty(), "覆灭后领地应全部释放。")
	_expect_true(failures, taiheng.dissolved_sim_tick > 0, "覆灭应记录 dissolved_sim_tick。")
	_expect_true(failures, taiheng.dissolve_reason_code != &"", "覆灭应记录非空原因码。")

	# 宗产化无主（接批次#93 pickup 回收闭环）。
	var item_after: Variant = world.items.get_item(owned_item.runtime_id)
	_expect_true(failures, item_after != null, "覆灭后宗产条目应仍存在。")
	if item_after != null:
		_expect_equal(failures, String(item_after.claimant_kind), "unowned", "覆灭后宗产应化为无主，供 pickup_item 回收。")
		_expect_equal(failures, item_after.claimant_runtime_id, 0, "覆灭后宗产 claimant 应为 0。")

	# 释放的领地确实回到无主。
	var released_cells: Array = dissolved_event.get("payload", {}).get("released_cell_runtime_ids", [])
	_expect_equal(failures, released_cells.size(), territory_before, "事件载荷应列出全部被释放领地。")


## 拒绝路径：同一次 process_month 中，未受影响的健康宗门应保持 active。
func _test_healthy_org_rejection(failures: Array[String], world: WorldState) -> void:
	var healthy: Variant = null
	for org_runtime_id: int in world.organizations.get_runtime_ids():
		var org: Variant = world.organizations.get_organization(org_runtime_id)
		if org == null or org.is_dissolved():
			continue
		if org.member_character_runtime_ids.size() > 0:
			healthy = org
			break
	if healthy == null:
		failures.append("M94 拒绝路径缺少健康宗门样本。")
		return
	_expect_equal(failures, String(healthy.lifecycle_status), "active", "健康宗门不应被误判为覆灭或濒危。")
	_expect_true(failures, healthy.is_operational(), "健康宗门应保持可运营。")
	_expect_true(failures, healthy.member_character_runtime_ids.size() > 0, "健康宗门成员不应被清空。")


## 存档往返：覆灭/活跃生命周期字段经 create_envelope → restore_from_envelope 后保持一致。
func _test_lifecycle_save_restore(failures: Array[String]) -> void:
	var context := _new_world_context(failures)
	if context.is_empty():
		return
	var world: WorldState = context["world"]
	var catalog: ConfigCatalog = context["catalog"]
	var lifecycle: RefCounted = LIFECYCLE_SCRIPT.new(catalog)
	var taiheng: Variant = world.organizations.get_organization_by_definition_id(&"organization_taiheng")
	# 抽干并覆灭（正式死亡结算）。
	for member_runtime_id: int in taiheng.member_character_runtime_ids.duplicate():
		_kill(world, member_runtime_id, failures)
	lifecycle.process_month(world)
	var healthy_oid: int = -1
	for org_runtime_id: int in world.organizations.get_runtime_ids():
		var org: Variant = world.organizations.get_organization(org_runtime_id)
		if org != null and not org.is_dissolved() and org.member_character_runtime_ids.size() > 0:
			healthy_oid = org_runtime_id
			break

	var save_service: RefCounted = SAVE_SERVICE_SCRIPT.new()
	var restored_result: Dictionary = save_service.restore_from_envelope(save_service.create_envelope(world, catalog), catalog)
	_expect_true(failures, restored_result.get("errors", []).is_empty(), "M94 存档恢复应成功。")
	if not restored_result.get("errors", []).is_empty():
		return
	var restored: WorldState = restored_result["world_state"]
	var r_taiheng: Variant = restored.organizations.get_organization_by_definition_id(&"organization_taiheng")
	_expect_true(failures, r_taiheng != null and r_taiheng.is_dissolved(), "读档后 taiheng 仍应为已覆灭墓碑。")
	if r_taiheng != null:
		_expect_equal(failures, r_taiheng.dissolve_reason_code, taiheng.dissolve_reason_code, "读档后覆灭原因码应一致。")
		_expect_true(failures, r_taiheng.member_character_runtime_ids.is_empty(), "读档后覆灭宗门成员仍应清空。")
	var r_healthy: Variant = restored.organizations.get_organization(healthy_oid)
	_expect_true(failures, r_healthy != null and String(r_healthy.lifecycle_status) == "active", "读档后健康宗门仍应为 active。")


## 反塌空：活跃宗门跌破下限时，持功法书的高境界散修应能在无主格立宗。
func _test_wanderer_founding(failures: Array[String], catalog: ConfigCatalog) -> void:
	var context := _new_world_context(failures)
	if context.is_empty():
		return
	var world: WorldState = context["world"]
	var lifecycle: RefCounted = LIFECYCLE_SCRIPT.new(catalog)

	# 取全部宗门运行 ID，保留第一个存活，覆灭其余三个（使活跃数 < MIN_ACTIVE_ORGANIZATIONS=3）。
	var all_org_ids: Array[int] = world.organizations.get_runtime_ids()
	if all_org_ids.size() < 4:
		failures.append("M94 立宗测试需要至少 4 个初始宗门，实际 %d。" % all_org_ids.size())
		return
	var survivor_oid: int = all_org_ids[0]
	var dissolved_oids: Array[int] = all_org_ids.slice(1, all_org_ids.size())

	# 选一个将被覆灭宗门的在世成员作为散修候选人。
	var wanderer: Variant = null
	var wanderer_org_oid: int = -1
	for oid: int in dissolved_oids:
		var org: Variant = world.organizations.get_organization(oid)
		if org == null:
			continue
		for member_runtime_id: int in org.member_character_runtime_ids:
			var candidate: Variant = world.characters.get_character(member_runtime_id)
			if candidate != null and candidate.life_state == &"alive":
				wanderer = candidate
				wanderer_org_oid = oid
				break
		if wanderer != null:
			break
	if wanderer == null:
		failures.append("M94 立宗测试找不到可作散修的在世成员。")
		return

	# 把候选人塑造成合格立宗者：无宗门、境界≥练气、持功法书、所在格无主。
	world.characters.set_organization(wanderer.runtime_id, 0)
	wanderer.organization_runtime_id = 0
	# 同步从原宗门成员列表移除（set_organization 只维护人物→宗门索引，成员列表由生命周期侧维护），
	# 否则"杀光原宗门成员"会把 wanderer 一并误杀，导致无法被选为创始人。
	var orig_org: Variant = world.organizations.get_organization(wanderer_org_oid)
	if orig_org != null:
		orig_org.member_character_runtime_ids.erase(wanderer.runtime_id)
	wanderer.realm_definition_id = &"realm_qi_refining"  # rank 2
	var manual := ITEM_SCRIPT.new()
	manual.runtime_id = world.allocate_runtime_id()
	manual.definition_id = &"item_test_manual"
	manual.location_runtime_id = wanderer.location_runtime_id
	manual.container_item_runtime_id = 0
	manual.claimant_kind = &"character"
	manual.claimant_runtime_id = wanderer.runtime_id
	manual.content_chapter_ids = [&"chapter_test_94"]
	world.items.add(manual)
	var wanderer_cell: Variant = world.map_state.get_cell(wanderer.cell_runtime_id)
	if wanderer_cell != null:
		wanderer_cell.owner_organization_runtime_id = 0

	# 覆灭其余三个宗门（含 wanderer 原属宗门）：正式结算死亡杀光成员。
	for oid: int in dissolved_oids:
		var org: Variant = world.organizations.get_organization(oid)
		if org == null:
			continue
		for member_runtime_id: int in org.member_character_runtime_ids.duplicate():
			_kill(world, member_runtime_id, failures)

	var result: Dictionary = lifecycle.process_month(world)
	_expect_true(failures, result.get("errors", []).is_empty(), "立宗路径不应产生运行期错误。")

	# 应出现 organization_founded 事件，且散修成为新宗门成员/掌门。
	var founded_event: Dictionary = {}
	for spec: Dictionary in result.get("event_specs", []):
		if String(spec["event_type"]) == "organization_founded":
			founded_event = spec
			break
	_expect_true(failures, not founded_event.is_empty(), "活跃宗门不足时应触发散修立宗（organization_founded）。")
	# 新立宗门应处于 active，且创始人成为其掌门与成员（验证立宗闭环，不绑定具体哪位散修被选中）。
	if not founded_event.is_empty():
		var new_org_id: int = int(founded_event["payload"].get("organization_runtime_id", -1))
		var founder_id: int = int(founded_event["payload"].get("founder_character_runtime_id", -1))
		var new_org: Variant = world.organizations.get_organization(new_org_id)
		_expect_true(failures, new_org != null and String(new_org.lifecycle_status) == "active", "新立宗门应处于 active。")
		if new_org != null:
			_expect_equal(failures, new_org.manager_character_runtime_id, founder_id, "创始人应被立为新宗门掌门。")
			_expect_true(failures, new_org.member_character_runtime_ids.has(founder_id), "创始人应作为成员进入新宗门。")
			var founder_char: Variant = world.characters.get_character(founder_id)
			_expect_true(failures, founder_char != null and founder_char.organization_runtime_id == new_org_id, "创始人的宗门归属应指向新宗门。")

	# 反塌空生效：活跃宗门数至少回到下限附近（原 1 + 新 1）。
	var active_count := 0
	for org_runtime_id: int in world.organizations.get_runtime_ids():
		var org: Variant = world.organizations.get_organization(org_runtime_id)
		if org != null and org.lifecycle_status == &"active":
			active_count += 1
	_expect_true(failures, active_count >= 2, "反塌空后活跃宗门应由 1 回升至至少 2。")


func _new_world_context(failures: Array[String]) -> Dictionary:
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result["errors"].is_empty():
		failures.append("M94 配置加载失败：%s" % " | ".join(config_result["errors"]))
		return {}
	var catalog: ConfigCatalog = config_result["catalog"]
	var world := WorldState.new()
	world.initialize(271828, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not errors.is_empty():
		failures.append("M94 默认建局失败：%s" % " | ".join(errors))
		return {}
	return {"catalog": catalog, "world": world}


func _expect_true(failures: Array[String], actual: bool, message: String) -> void:
	if not actual:
		failures.append(message)


## 正式死亡结算（走 settle_death），避免直接置 life_state=dead 绕过"完整结算"导致存档校验失败。
func _kill(world: WorldState, character_runtime_id: int, failures: Array[String]) -> void:
	var svc: RefCounted = DEATH_SCRIPT.new()
	var result: Dictionary = svc.settle_death(world, character_runtime_id, &"test_execution", 0, 0)
	if not result.get("errors", []).is_empty():
		failures.append("M94 死亡结算失败(人物%d)：%s" % [character_runtime_id, " | ".join(result["errors"])])


func _expect_false(failures: Array[String], actual: bool, message: String) -> void:
	if actual:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
