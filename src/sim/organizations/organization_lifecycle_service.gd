class_name OrganizationLifecycleService
extends RefCounted

## 宗门生命周期的唯一权威。
## 状态机：active ↔ declining → dissolved。declining 为纯状态标记（由"成员≤阈值 或 掌门空缺"派生），无副作用。
## 覆灭结算：成员散伙、领地释放、任职终止、任务/预留/上架撤销、宗产化为无主（可被 pickup_item 回收）。
## 立宗（rise 源头）：降低门槛——境界≥练气 + 掌握功法传承 + 身处无主宏格的散修即可立宗，受 MAX_ORGANIZATIONS 上限约束。

const ORGANIZATION_SCRIPT := preload("res://src/sim/state/organizations/organization_state.gd")
const APPOINTMENT_SCRIPT := preload("res://src/sim/state/organizations/organization_position_appointment_state.gd")
const ASSET_TRANSFER_SCRIPT := preload("res://src/sim/economy/asset_transfer_service.gd")
const MINUTES_PER_STANDARD_MONTH: int = 30 * 1440

# 濒危判定：在世成员不超过此数即进入 declining（仅作状态派生阈值，declining 退回纯标记，无副作用）。
const DECLINE_ALIVE_MEMBER_THRESHOLD: int = 3
# 宽限期：连续处于 declining 且未复苏满该月数即覆灭（覆灭清算保留，见 _dissolve）。
const DECLINE_GRACE_MONTHS: int = 36
# 复苏阈值：在世成员回到该数以上则脱离 declining。
const RECOVERY_ALIVE_MEMBER_THRESHOLD: int = 4
# S8 A：立宗新生保护期——立宗后该月数内不触发 declining（人死光仍按 no_surviving_members 覆灭）。
const FOUNDING_PROTECTION_MONTHS: int = 12
# S8 B：立宗带追随者——创始人在世散修中招募该数名追随者起步（起始 4 人 ≥ 复苏线，不立即 declining）。
const FOUNDING_FOLLOWER_COUNT: int = 3
# 全球宗门上限（当前版本阶段）：仅当"当前非覆灭宗门数 < 10"且 founder 资格满足才允许立宗。
const MAX_ORGANIZATIONS: int = 10
# 立宗门槛：境界 rank（练气=2）。
const FOUNDING_MIN_REALM_RANK: int = 2
const FOUNDING_STREAM: StringName = &"organization"  # 复用既有随机流，避免随机快照 schema 变更
const FOUNDING_SUFFIXES: Array[String] = ["宗", "门", "谷", "阁", "观", "洞天"]

var _assets: RefCounted
var _realm_rank_by_id: Dictionary = {}
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	if catalog == null:
		_errors.append("宗门生命周期服务缺少配置目录。")
		return
	_assets = ASSET_TRANSFER_SCRIPT.new(catalog)
	_errors.append_array(_assets.get_errors())
	for row: Dictionary in catalog.get_csv_rows(&"realms"):
		_realm_rank_by_id[StringName(row["realm_id"])] = int(row["rank"])
	if _realm_rank_by_id.is_empty():
		_errors.append("宗门生命周期服务缺少境界定义。")


func get_errors() -> Array[String]:
	return _errors.duplicate()


func process_month(world_state: WorldState) -> Dictionary:
	var event_specs: Array[Dictionary] = []
	var errors: Array[String] = []
	if not _errors.is_empty():
		return {"errors": _errors.duplicate(), "event_specs": event_specs}
	for organization_runtime_id: int in world_state.organizations.get_runtime_ids():
		var organization: Variant = world_state.organizations.get_organization(organization_runtime_id)
		if organization == null or organization.is_dissolved():
			continue
		event_specs.append_array(_ensure_leadership(world_state, organization))
		event_specs.append_array(_advance_lifecycle(world_state, organization))
	event_specs.append_array(_maybe_found_organization(world_state))
	return {"errors": errors, "event_specs": event_specs}


## 继任：掌门身故则由在世成员中境界最高者接掌，并登记新的宗主任职。
func _ensure_leadership(world_state: WorldState, organization: Variant) -> Array[Dictionary]:
	var event_specs: Array[Dictionary] = []
	var manager: Variant = world_state.characters.get_character(organization.manager_character_runtime_id)
	if manager != null and manager.life_state == &"alive":
		return event_specs
	var successor: Variant = _select_successor(world_state, organization)
	if successor == null:
		return event_specs
	var previous_manager_runtime_id: int = organization.manager_character_runtime_id
	organization.manager_character_runtime_id = successor.runtime_id
	if not _grant_leader_appointment(world_state, organization, successor):
		organization.manager_character_runtime_id = previous_manager_runtime_id
		return event_specs
	successor.decision_state.cognition.add_known_organization(organization.runtime_id)
	event_specs.append({
		"actor_ids": [successor.runtime_id],
		"event_type": &"organization_leadership_succeeded",
		"payload": {
			"organization_runtime_id": organization.runtime_id,
			"predecessor_character_runtime_id": previous_manager_runtime_id,
			"successor_character_runtime_id": successor.runtime_id,
		},
		"priority": 33,
		"result_code": &"sect_leader_succeeded",
		"target_ids": [organization.runtime_id, successor.runtime_id],
	})
	return event_specs


func _select_successor(world_state: WorldState, organization: Variant) -> Variant:
	var best: Variant = null
	var best_key: Array = []
	for character_runtime_id: int in organization.member_character_runtime_ids:
		var candidate: Variant = world_state.characters.get_character(character_runtime_id)
		if candidate == null or candidate.life_state != &"alive":
			continue
		var merit: int = int(organization.merit_value_by_character.get(str(candidate.runtime_id), organization.merit_value_by_character.get(candidate.runtime_id, 0)))
		var key: Array = [_realm_rank(candidate), merit, -candidate.runtime_id]
		if best == null or _is_greater_key(key, best_key):
			best = candidate
			best_key = key
	return best


func _is_greater_key(left: Array, right: Array) -> bool:
	for index: int in range(left.size()):
		if int(left[index]) != int(right[index]):
			return int(left[index]) > int(right[index])
	return false


func _grant_leader_appointment(world_state: WorldState, organization: Variant, holder: Variant) -> bool:
	for appointment: RefCounted in organization.position_appointments:
		if appointment.position_definition_id != &"position_sect_leader" or appointment.status != &"active":
			continue
		if appointment.holder_character_runtime_id == holder.runtime_id:
			return true
		appointment.status = &"ended"
		appointment.ended_sim_tick = maxi(1, world_state.absolute_sim_tick)
		appointment.revision += 1
	var appointment := APPOINTMENT_SCRIPT.new()
	appointment.runtime_id = world_state.allocate_runtime_id()
	appointment.organization_runtime_id = organization.runtime_id
	appointment.position_definition_id = &"position_sect_leader"
	appointment.holder_character_runtime_id = holder.runtime_id
	appointment.started_sim_tick = maxi(0, world_state.absolute_sim_tick)
	appointment.status = &"active"
	return world_state.organizations.add_appointment(organization.runtime_id, appointment)


## 状态机推进：active ↔ declining → dissolved。
func _advance_lifecycle(world_state: WorldState, organization: Variant) -> Array[Dictionary]:
	var event_specs: Array[Dictionary] = []
	var alive_members: int = _alive_member_count(world_state, organization)
	organization.peak_alive_member_count = maxi(organization.peak_alive_member_count, alive_members)
	organization.peak_territory_cell_count = maxi(organization.peak_territory_cell_count, organization.territory_cell_runtime_ids.size())
	var manager: Variant = world_state.characters.get_character(organization.manager_character_runtime_id)
	var leaderless: bool = manager == null or manager.life_state != &"alive"
	if alive_members <= 0:
		return _dissolve(world_state, organization, &"no_surviving_members")
	if leaderless and alive_members <= 0:
		return _dissolve(world_state, organization, &"leadership_vacuum")
	var endangered: bool = alive_members <= DECLINE_ALIVE_MEMBER_THRESHOLD or leaderless
	# S8 A：新生保护期——立宗后 FOUNDING_PROTECTION_MONTHS 月内不进入 declining
	# （立宗即 1 人是结构性起点，直接判 declining 等于"立宗即判死缓"；人死光仍走 no_surviving_members）。
	var within_protection: bool = organization.founded_sim_tick > 0 \
		and (world_state.absolute_sim_tick - organization.founded_sim_tick) < FOUNDING_PROTECTION_MONTHS * MINUTES_PER_STANDARD_MONTH
	if organization.lifecycle_status == &"declining":
		if not endangered and alive_members >= RECOVERY_ALIVE_MEMBER_THRESHOLD:
			organization.lifecycle_status = &"active"
			organization.decline_started_sim_tick = 0
			event_specs.append(_lifecycle_event(organization, &"organization_recovered", &"decline_recovered", {
				"alive_member_count": alive_members,
			}))
			return event_specs
		var elapsed_months: int = int((world_state.absolute_sim_tick - organization.decline_started_sim_tick) / MINUTES_PER_STANDARD_MONTH)
		if elapsed_months >= DECLINE_GRACE_MONTHS:
			return _dissolve(world_state, organization, &"prolonged_decline")
		return event_specs
	if endangered and not within_protection:
		organization.lifecycle_status = &"declining"
		organization.decline_started_sim_tick = world_state.absolute_sim_tick
		event_specs.append(_lifecycle_event(organization, &"organization_declined", &"survival_crisis_entered", {
			"alive_member_count": alive_members,
			"leaderless": leaderless,
		}))
	return event_specs


func _dissolve(world_state: WorldState, organization: Variant, reason_code: StringName) -> Array[Dictionary]:
	var event_specs: Array[Dictionary] = []
	var released_member_ids: Array[int] = []
	for character_runtime_id: int in organization.member_character_runtime_ids.duplicate():
		var member: Variant = world_state.characters.get_character(character_runtime_id)
		if member == null:
			continue
		member.cultivation_state.assigned_inheritance_item_runtime_id = 0
		member.cultivation_state.assigned_inheritance_chapter_id = &""
		member.cultivation_state.inheritance_assigned_sim_tick = -1
		member.cultivation_state.state_version += 1
		for commitment: RefCounted in member.decision_state.organization_task_commitments:
			if commitment.status == &"active":
				# 承诺白名单只有 active/fulfilled/released/violated——"cancelled" 是非法值。
				# 宗门覆灭属外部原因解除，非人物违约，故记 released + 终态阶段 failed。
				commitment.status = &"released"
				commitment.stage = &"failed"
				commitment.last_result_code = &"organization_dissolved"
				commitment.revision += 1
		member.decision_state.decision_state_version += 1
		world_state.characters.set_organization(character_runtime_id, 0)
		if member.life_state == &"alive":
			released_member_ids.append(character_runtime_id)
			member.decision_state.cognition.add_info_item(
				character_runtime_id, &"intel", organization.runtime_id, 0, &"organization_dissolved",
				&"high", &"identified", "%s已然覆灭" % organization.display_name, &"witness",
				world_state.absolute_sim_tick, world_state.allocate_runtime_id())
	organization.member_character_runtime_ids.clear()
	for appointment: RefCounted in organization.position_appointments:
		if appointment.status == &"active":
			appointment.status = &"ended"
			appointment.ended_sim_tick = maxi(1, world_state.absolute_sim_tick)
			appointment.revision += 1
	for issue: RefCounted in organization.issues:
		if issue.is_active():
			issue.status = &"invalid"
			issue.close_reason_code = &"organization_dissolved"
			issue.revision += 1
	for reservation: RefCounted in organization.reservations:
		if reservation.is_blocking():
			reservation.status = &"released"
			reservation.ended_sim_tick = world_state.absolute_sim_tick
			reservation.last_result_code = &"organization_dissolved"
			reservation.revision += 1
	for task: RefCounted in organization.tasks:
		if task.is_open():
			task.status = &"cancelled"
			task.revision += 1
	for listing: RefCounted in organization.shop_listings:
		if listing.status == &"active":
			listing.status = &"withdrawn"
			listing.revision += 1
	var released_cell_ids: Array[int] = world_state.organizations.release_all_territory(
		organization.runtime_id, world_state.map_state, world_state.absolute_sim_tick)
	var released_item_ids: Array[int] = _release_organization_assets(world_state, organization)
	organization.resources = {}
	organization.merit_value_by_character = {}
	organization.contribution_points_by_character = {}
	organization.task_quota_usage = {}
	organization.lifecycle_status = &"dissolved"
	organization.dissolved_sim_tick = maxi(1, world_state.absolute_sim_tick)
	organization.dissolve_reason_code = reason_code
	organization.decline_started_sim_tick = 0
	event_specs.append({
		"actor_ids": released_member_ids.duplicate(),
		"event_type": &"organization_dissolved",
		"payload": {
			"dissolve_reason_code": String(reason_code),
			"organization_runtime_id": organization.runtime_id,
			"peak_alive_member_count": organization.peak_alive_member_count,
			"peak_territory_cell_count": organization.peak_territory_cell_count,
			"released_cell_runtime_ids": released_cell_ids.duplicate(),
			"released_item_runtime_ids": released_item_ids.duplicate(),
			"released_member_runtime_ids": released_member_ids.duplicate(),
		},
		"priority": 29,
		"result_code": reason_code,
		"target_ids": [organization.runtime_id] + released_member_ids,
	})
	return event_specs


## 宗产化为无主：留在驻地，可被 pickup_item 作业回收（接批次#93 战利品/回收闭环）。
func _release_organization_assets(world_state: WorldState, organization: Variant) -> Array[int]:
	var released: Array[int] = []
	if _assets == null:
		return released
	for item_data: Dictionary in world_state.items.to_canonical_array():
		if StringName(item_data["claimant_kind"]) != &"organization" or int(item_data["claimant_runtime_id"]) != organization.runtime_id:
			continue
		var item_runtime_id: int = int(item_data["runtime_id"])
		var item: Variant = world_state.items.get_item(item_runtime_id)
		if item == null:
			continue
		if item.container_item_runtime_id > 0:
			item.claimant_kind = &"unowned"
			item.claimant_runtime_id = 0
			released.append(item_runtime_id)
			continue
		var destination: int = item.location_runtime_id if item.location_runtime_id > 0 else organization.base_location_runtime_id
		var result: Dictionary = _assets.transfer_custody(world_state, item_runtime_id, &"location", destination, &"unowned", 0)
		if bool(result.get("accepted", false)):
			released.append(item_runtime_id)
	released.sort()
	return released


## 立宗（rise 源头）：降低门槛——任何在世散修，只要境界≥练气、认知掌握至少一门功法传承、
## 且身处一块无主宏格，即可立宗（认领该整块无主宏格）。立宗数受全局上限 MAX_ORGANIZATIONS 约束。
## 不再要求"物理持书 + 无主格"的苛刻组合，也不依赖全局宗门计数门。
func _maybe_found_organization(world_state: WorldState) -> Array[Dictionary]:
	var event_specs: Array[Dictionary] = []
	var non_dissolved_count: int = 0
	for organization_runtime_id: int in world_state.organizations.get_runtime_ids():
		var organization: Variant = world_state.organizations.get_organization(organization_runtime_id)
		if organization != null and not organization.is_dissolved():
			non_dissolved_count += 1
	if non_dissolved_count >= MAX_ORGANIZATIONS:
		return event_specs
	var founder: Variant = null
	var founder_key: Array = []
	for character_runtime_id: int in world_state.characters.get_runtime_ids():
		var candidate: Variant = world_state.characters.get_character(character_runtime_id)
		if candidate == null or candidate.life_state != &"alive" or candidate.organization_runtime_id > 0:
			continue
		if _realm_rank(candidate) < FOUNDING_MIN_REALM_RANK:
			continue
		# "认知掌握至少一门功法传承"：认知层识得本境界功法书即可立宗（知识库是出生自带的本境界认知，
		# 不要求物理持书、也不要求研习掌握 mastered——那是突破的事，与立宗资格无关）。
		# 2026-08-14 S8 修复：原实现误查 mastered_chapter_ids（实际掌握），与注释"认知掌握"语义不符，
		# 导致建局散修几乎无立宗资格（20 年仅 2 次立宗，活跃宗门跌破审计下限）。
		if candidate.knowledge_state == null or not candidate.knowledge_state.has_any_knowledge_of_kind(&"technique"):
			continue
		var cell: Variant = world_state.map_state.get_cell(candidate.cell_runtime_id)
		if cell == null or cell.owner_organization_runtime_id > 0:
			continue
		# S8 修复：战争进行中的格不得立宗（守卫战结算会直接把 owner 判给攻方，
		# 导致立宗宗门的 territory 列表残留不一致——territory_economy 报非法格子）。
		if world_state.territory_wars.has(str(cell.runtime_id)):
			continue
		if world_state.map_state.get_location(candidate.location_runtime_id) == null:
			continue
		var key: Array = [_realm_rank(candidate), -candidate.runtime_id]
		if founder == null or _is_greater_key(key, founder_key):
			founder = candidate
			founder_key = key
	if founder == null:
		return event_specs
	return _found_organization(world_state, founder)


func _found_organization(world_state: WorldState, founder: Variant) -> Array[Dictionary]:
	var event_specs: Array[Dictionary] = []
	var organization := ORGANIZATION_SCRIPT.new()
	organization.runtime_id = world_state.allocate_runtime_id()
	organization.definition_id = StringName("organization_founded_%d" % organization.runtime_id)
	var suffix: String = FOUNDING_SUFFIXES[world_state.random_streams.next_int_range(FOUNDING_STREAM, 0, FOUNDING_SUFFIXES.size())]
	organization.display_name = "%s%s" % [founder.display_name, suffix]
	organization.base_location_runtime_id = founder.location_runtime_id
	organization.manager_character_runtime_id = founder.runtime_id
	organization.lifecycle_status = &"active"
	organization.founded_sim_tick = world_state.absolute_sim_tick  # S8 A：新生保护期起点
	var founding_rice: int = int(founder.cultivation_state.immortal_rice_units / 2)
	var founding_qi: int = int(founder.cultivation_state.immortal_qi_units / 2)
	organization.resources = {
		"immortal_rice_units": founding_rice,
		"immortal_qi_units": founding_qi,
		"management_budget_units": 0,
		"deferred_wage_rice": 0,
		"deferred_task_reward_rice": 0,
	}
	if not world_state.organizations.add(organization):
		return event_specs
	founder.cultivation_state.immortal_rice_units -= founding_rice
	founder.cultivation_state.immortal_qi_units -= founding_qi
	founder.cultivation_state.state_version += 1
	organization.member_character_runtime_ids = [founder.runtime_id]
	world_state.characters.set_organization(founder.runtime_id, organization.runtime_id)
	if not _grant_leader_appointment(world_state, organization, founder):
		# 任职登记失败即整体回滚为散修，避免留下无宗主的半成品宗门。
		world_state.characters.set_organization(founder.runtime_id, 0)
		founder.cultivation_state.immortal_rice_units += founding_rice
		founder.cultivation_state.immortal_qi_units += founding_qi
		organization.member_character_runtime_ids.clear()
		organization.lifecycle_status = &"dissolved"
		organization.dissolved_sim_tick = maxi(1, world_state.absolute_sim_tick)
		organization.dissolve_reason_code = &"founding_failed"
		return event_specs
	# S8 B：立宗带追随者——确定性招募在世散修起步（同格优先、境界高优先、id 小优先）。
	# 起始 4 人（创始人+3 追随）≥ 复苏线，新宗门不立即 declining，符合"开宗立派有人投奔"叙事。
	var follower_ids: Array[int] = _select_followers(world_state, founder)
	for follower_id: int in follower_ids:
		var follower: Variant = world_state.characters.get_character(follower_id)
		if follower == null:
			continue
		organization.member_character_runtime_ids.append(follower_id)
		world_state.characters.set_organization(follower_id, organization.runtime_id)
		follower.decision_state.cognition.add_known_organization(organization.runtime_id)
		follower.cultivation_state.state_version += 1
	organization.member_character_runtime_ids.sort()
	var cell: Variant = world_state.map_state.get_cell(founder.cell_runtime_id)
	world_state.organizations.claim_unowned_cell(organization.runtime_id, cell, world_state.absolute_sim_tick)
	founder.decision_state.cognition.add_known_organization(organization.runtime_id)
	event_specs.append({
		"actor_ids": [founder.runtime_id],
		"event_type": &"organization_founded",
		"payload": {
			"base_location_runtime_id": organization.base_location_runtime_id,
			"founder_character_runtime_id": founder.runtime_id,
			"organization_runtime_id": organization.runtime_id,
			"territory_cell_runtime_id": founder.cell_runtime_id,
		},
		"priority": 29,
		"result_code": &"organization_founded_by_wanderer",
		"target_ids": [organization.runtime_id, founder.runtime_id],
	})
	return event_specs


# S8 B：确定性选追随者——在世散修中同格优先、境界高优先、id 小优先（与立宗 founder 选择口径一致）。
func _select_followers(world_state: WorldState, founder: Variant) -> Array[int]:
	var candidates: Array[Dictionary] = []
	for cid: int in world_state.characters.get_runtime_ids():
		var c: Variant = world_state.characters.get_character(cid)
		if c == null or c.life_state != &"alive" or int(c.organization_runtime_id) != 0:
			continue
		if c.runtime_id == founder.runtime_id:
			continue
		candidates.append({
			"cid": c.runtime_id,
			"same_cell": int(c.cell_runtime_id) == int(founder.cell_runtime_id),
			"rank": _realm_rank(c),
		})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if bool(a["same_cell"]) != bool(b["same_cell"]):
			return bool(a["same_cell"])
		if int(a["rank"]) != int(b["rank"]):
			return int(a["rank"]) > int(b["rank"])
		return int(a["cid"]) < int(b["cid"])
	)
	var result: Array[int] = []
	for i: int in range(mini(candidates.size(), FOUNDING_FOLLOWER_COUNT)):
		result.append(int(candidates[i]["cid"]))
	return result


func _alive_member_count(world_state: WorldState, organization: Variant) -> int:
	var result: int = 0
	for character_runtime_id: int in organization.member_character_runtime_ids:
		var member: Variant = world_state.characters.get_character(character_runtime_id)
		if member != null and member.life_state == &"alive":
			result += 1
	return result


func _realm_rank(character: Variant) -> int:
	return int(_realm_rank_by_id.get(character.realm_definition_id, 0))


func _lifecycle_event(organization: Variant, event_type: StringName, result_code: StringName, payload: Dictionary) -> Dictionary:
	var event_payload: Dictionary = payload.duplicate(true)
	event_payload["organization_runtime_id"] = organization.runtime_id
	return {
		"actor_ids": [organization.manager_character_runtime_id],
		"event_type": event_type,
		"payload": event_payload,
		"priority": 34,
		"result_code": result_code,
		"target_ids": [organization.runtime_id],
	}
