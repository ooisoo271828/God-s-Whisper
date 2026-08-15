class_name TerritoryWarService
extends RefCounted

# =============================================================
# 领地争夺战系统（1.9 · 从零建）
# 统一规则：领地"只能因战败而失去"（整块丢失），或覆灭时全部释放；绝无按比例/按状态释放。
# 本服务管理"领地大阵"攻防：攻方在时限内打爆大阵 = 胜利 → 整块易主；
# 时限内未打爆 = 守方胜。参战全程依赖单位自我意愿（管理层发起 / 成员自愿前往助战守阵）。
#
# 状态存于 world_state.territory_wars（按 cell_runtime_id 索引）与 world_state.territory_protection_until
# （保护期，按 cell_runtime_id → tick）。均为运行时态，不入 data_manifest 契约。
#
# 战斗采用自包含的多方结算（不接入完整 combat_service 逐 tick 循环，避免脆弱集成）：
# 每月 process_month 汇总大阵所在地点的攻/守方成员战力，对大阵承伤；大阵反击使攻方轻伤。
# 空白地（无主）由系统卫兵（guard_hp/guard_power）代守，避免无代价圈地。
# =============================================================

const STREAM: StringName = &"territory_war"
const MINUTES_PER_STANDARD_MONTH: int = 30 * 1440

# S5（2026-08-14）：战争任务——宣战/被宣战时宗门发布出战/守阵任务，成员认领后前往大阵参战。
const TASK_SCRIPT := preload("res://src/sim/state/organizations/organization_task_state.gd")
const SLOT_SCRIPT := preload("res://src/sim/state/organizations/organization_task_participant_slot_state.gd")

# 发起成本（消耗公会资源，防无限宣战）——2026-08-14 调高：宣战更慎重
const WAR_COST_QI: int = 120
const WAR_COST_RICE: int = 120
# 每宗门每月自愿发起战争的概率（千分比）——2026-08-14 修复随机流后校准：
# 原 15‰ 被"roll 恒 -1"假象放大成 240 次/20 年；真概率下 15‰ 太低（4 宗门 36 月仅 ~1.4 次）。
# 30‰ ≈ 3%/月/宗门：4 宗门 36 月期望 ~4.3 次，有戏可看且受 120 成本约束不至于刷屏。
const INITIATE_PER_1000: int = 30
# 攻防时限（月）——2026-08-14 S5 后校准：6 月窗口对"认领→移动→驻守→累计伤害"太紧
# （实测 120 月 12 场 0 胜，成员移动到大阵耗 2-3 月，剩余窗口不足以破守卫）。
# 10 月：给移动+驻守留足窗口；2 个练气驻守 2.6 月可破 100HP 守卫，攻方有真实赢面。
const WAR_MONTHS_LIMIT: int = 10
# 大阵基础血量 + 守方成员加成
const ARRAY_HP_BASE: int = 200
const ARRAY_HP_PER_MEMBER: int = 12
# 空白地卫兵——2026-08-14 调低：原 150HP/120 战力使单人练气有效伤害为负（0 胜根因之一），
# 现 100HP/60 战力：单人练气有效伤害 4/月（可磨但极慢）、三人 57/月（有组织快速拿下）
const GUARD_HP_BASE: int = 100
const GUARD_POWER_BASE: int = 60
# 贡献奖励池（按伤害占比分配攻方宗资源）
const REWARD_POOL_QI: int = 60
const REWARD_POOL_RICE: int = 60


# 每月推进：先结算现有战争，再按管理层自愿低概率发起新战争。
func process_month(world_state: Variant) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	if world_state.territory_wars == null:
		world_state.territory_wars = {}
	if world_state.territory_protection_until == null:
		world_state.territory_protection_until = {}
	var wars: Dictionary = world_state.territory_wars
	for cell_key in wars.keys():
		var war: Dictionary = wars[cell_key]
		if bool(war.get("finished", false)):
			continue
		events.append_array(_advance_war(world_state, war, int(cell_key)))
	for cell_key in wars.keys():
		if bool(wars[cell_key].get("finished", false)):
			wars.erase(cell_key)
	events.append_array(_maybe_declare_wars(world_state))
	return events


func declare_war(world_state: Variant, attacker_org_id: int, cell_runtime_id: int) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	var cell: Variant = world_state.map_state.get_cell(cell_runtime_id)
	if cell == null:
		return events
	var defender_org_id: int = int(cell.owner_organization_runtime_id)
	var array_loc: int = int(cell.storage_location_runtime_id)
	if array_loc <= 0 and cell.location_runtime_ids.size() > 0:
		array_loc = int(cell.location_runtime_ids[0])
	var attacker_org: Variant = world_state.organizations.get_organization(attacker_org_id)
	if attacker_org == null:
		return events
	if int(attacker_org.resources.get("immortal_qi_units", 0)) < WAR_COST_QI or int(attacker_org.resources.get("immortal_rice_units", 0)) < WAR_COST_RICE:
		return events
	attacker_org.resources["immortal_qi_units"] = int(attacker_org.resources.get("immortal_qi_units", 0)) - WAR_COST_QI
	attacker_org.resources["immortal_rice_units"] = int(attacker_org.resources.get("immortal_rice_units", 0)) - WAR_COST_RICE
	var defender_member_count: int = 0
	if defender_org_id > 0:
		var defender_org: Variant = world_state.organizations.get_organization(defender_org_id)
		if defender_org != null:
			defender_member_count = defender_org.member_character_runtime_ids.size()
	var array_max_hp: int = ARRAY_HP_BASE + defender_member_count * ARRAY_HP_PER_MEMBER
	var war: Dictionary = {
		"attacker_org_id": attacker_org_id,
		"defender_org_id": defender_org_id,
		"cell_runtime_id": cell_runtime_id,
		"array_location_runtime_id": array_loc,
		"array_hp": array_max_hp,
		"array_max_hp": array_max_hp,
		"guard_hp": GUARD_HP_BASE,
		"guard_power": GUARD_POWER_BASE,
		"started_tick": world_state.absolute_sim_tick,
		"deadline_tick": world_state.absolute_sim_tick + WAR_MONTHS_LIMIT * MINUTES_PER_STANDARD_MONTH,
		"participant_damage": {},
		"finished": false,
	}
	world_state.territory_wars[str(cell_runtime_id)] = war
	events.append(_war_event("territory_war_declared", attacker_org_id, defender_org_id, cell_runtime_id, array_loc, "siege_declared"))
	# S5：宣战即发布战争任务——攻方发"出战"、守方（若有主）发"守阵"，全员可领。
	events.append_array(_publish_war_tasks(world_state, war, cell_runtime_id, attacker_org_id, defender_org_id, array_loc))
	return events


# S5：发布战争任务（攻方 war_attack / 守方 war_defend）。
# 直接构造任务对象（不走决议管道——战争本身已是管理层决策），open_recruitment 全员可领，
# 目标 = 大阵地点（source/target_location_runtime_id = array_location）。一次任务对应一场战争。
func _publish_war_tasks(world_state: Variant, war: Dictionary, cell_runtime_id: int, attacker_org_id: int, defender_org_id: int, array_loc: int) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	var deadline_tick: int = int(war.get("deadline_tick", world_state.absolute_sim_tick + WAR_MONTHS_LIMIT * MINUTES_PER_STANDARD_MONTH))
	if attacker_org_id > 0:
		var atk_task: Dictionary = _build_war_task(world_state, attacker_org_id, cell_runtime_id, array_loc, &"war_attack", deadline_tick)
		if not atk_task.is_empty():
			events.append(_war_event("organization_task_published", attacker_org_id, defender_org_id, cell_runtime_id, array_loc, "war_attack_published"))
	if defender_org_id > 0:
		var def_task: Dictionary = _build_war_task(world_state, defender_org_id, cell_runtime_id, array_loc, &"war_defend", deadline_tick)
		if not def_task.is_empty():
			events.append(_war_event("organization_task_published", defender_org_id, attacker_org_id, cell_runtime_id, array_loc, "war_defend_published"))
	return events


func _build_war_task(world_state: Variant, org_id: int, cell_runtime_id: int, array_loc: int, task_type: StringName, deadline_tick: int) -> Dictionary:
	var organization: Variant = world_state.organizations.get_organization(org_id)
	if organization == null:
		return {}
	var manager: Variant = world_state.characters.get_character(organization.manager_character_runtime_id)
	if manager == null or manager.life_state != &"alive":
		return {}
	if array_loc <= 0:
		return {}
	var eligible: Array[int] = []
	for mid: int in organization.member_character_runtime_ids:
		var member: Variant = world_state.characters.get_character(mid)
		if member != null and member.life_state == &"alive":
			eligible.append(mid)
	if eligible.is_empty():
		return {}
	eligible.sort()
	var task := TASK_SCRIPT.new()
	task.runtime_id = world_state.allocate_runtime_id()
	task.organization_runtime_id = org_id
	task.source_decision_runtime_id = 0  # 战争任务无来源决议（validate 已豁免 war 类型）
	task.template_id = task_type
	task.task_type = task_type
	task.publication_mode = &"open_recruitment"
	task.task_scope = &"single"
	task.publisher_character_runtime_id = organization.manager_character_runtime_id
	task.publisher_appointment_runtime_id = _manager_appointment_id(organization)
	task.permission_basis_ids = [&"publish_tasks"]
	task.objective_code = &"siege_contribution" if task_type == &"war_attack" else &"defense_contribution"
	task.target_item_runtime_id = 0
	task.source_location_runtime_id = array_loc
	task.target_location_runtime_id = array_loc
	task.target_cell_runtime_id = cell_runtime_id
	task.required_slot_count = 1
	task.base_merit_value = 20
	task.base_contribution_points = 20
	task.outcome_rule_id = &"siege_contribution_rewarded" if task_type == &"war_attack" else &"defense_contribution_rewarded"
	task.responsibility_rule_id = &"responsibility_by_observable_breach"
	task.quota_tier = &"medium"
	task.reward_rice = 0  # 奖励由战争结算按贡献发，不走常规任务奖励
	task.token_reward = 0
	task.created_sim_tick = world_state.absolute_sim_tick
	task.published_sim_tick = world_state.absolute_sim_tick
	task.delivered_sim_tick = world_state.absolute_sim_tick
	task.deadline_sim_tick = deadline_tick
	task.status = &"delivered"
	task.revision = 3
	task.last_result_code = &"war_task_published_and_delivered"
	# S5：war 任务为每名合格成员各建一个独立席位（多 slot），认领互不影响——
	# 一场战争允许多人同时参战（单人月伤不足以破守卫）。task 保持 delivered 直到战争结算关闭。
	task.participant_slot_runtime_ids.assign([])
	task.required_slot_count = eligible.size()
	var validation_errors: Array[String] = task.validate("宗门%d" % org_id)
	if not validation_errors.is_empty():
		return {}
	if not world_state.organizations.add_task(org_id, task):
		return {}
	var slot_ids: Array[int] = []
	for eligible_id: int in eligible:
		var slot := SLOT_SCRIPT.new()
		slot.runtime_id = world_state.allocate_runtime_id()
		slot.organization_runtime_id = org_id
		slot.task_runtime_id = task.runtime_id
		slot.role_id = &"warrior" if task_type == &"war_attack" else &"guardian"
		slot.publication_mode = &"open_recruitment"
		slot.assigned_character_runtime_id = 0
		slot.eligible_character_runtime_ids = [eligible_id]
		slot.delivered_character_runtime_ids = [eligible_id]
		slot.status = &"delivered"
		slot.created_sim_tick = world_state.absolute_sim_tick
		slot.delivered_sim_tick = world_state.absolute_sim_tick
		slot.revision = 2
		slot.last_result_code = &"war_task_notice_delivered"
		var slot_errors: Array[String] = slot.validate("宗门%d" % org_id)
		if not slot_errors.is_empty():
			continue
		if not world_state.organizations.add_task_slot(org_id, slot):
			continue
		slot_ids.append(slot.runtime_id)
	if slot_ids.is_empty():
		return {}
	task.participant_slot_runtime_ids.assign(slot_ids)
	task.revision += 1
	return {"task_runtime_id": task.runtime_id, "task_type": String(task_type)}


func _manager_appointment_id(organization: Variant) -> int:
	for appointment: RefCounted in organization.position_appointments:
		if appointment.holder_character_runtime_id == organization.manager_character_runtime_id and appointment.status == &"active":
			return appointment.runtime_id
	return 0


# —— 查询接口（供 job_scheduler 派工判定）——
func active_war_for_attacker(world_state: Variant, org_id: int) -> Variant:
	if world_state.territory_wars == null:
		return null
	for key in world_state.territory_wars.keys():
		var w: Dictionary = world_state.territory_wars[key]
		if not bool(w.get("finished", false)) and int(w["attacker_org_id"]) == org_id:
			return w
	return null


func active_war_for_defender(world_state: Variant, org_id: int) -> Variant:
	if world_state.territory_wars == null:
		return null
	for key in world_state.territory_wars.keys():
		var w: Dictionary = world_state.territory_wars[key]
		if not bool(w.get("finished", false)) and int(w["defender_org_id"]) == org_id:
			return w
	return null


func cell_array_location(world_state: Variant, cell_runtime_id: int) -> int:
	if world_state.territory_wars == null:
		return 0
	var w: Dictionary = world_state.territory_wars.get(str(cell_runtime_id), {})
	return int(w.get("array_location_runtime_id", 0))


# —— 内部：战争推进 ——
func _advance_war(world_state: Variant, war: Dictionary, cell_runtime_id: int) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	var array_loc: int = int(war["array_location_runtime_id"])
	var attacker_org_id: int = int(war["attacker_org_id"])
	var defender_org_id: int = int(war["defender_org_id"])
	var attackers: Array = _participants_at(world_state, array_loc, attacker_org_id)
	var defenders: Array = _participants_at(world_state, array_loc, defender_org_id)
	var attacker_power: int = 0
	for a in attackers:
		var p: int = _char_power(a)
		attacker_power += p
		war["participant_damage"][str(a.runtime_id)] = int(war["participant_damage"].get(str(a.runtime_id), 0)) + p
	var defender_power: int = 0
	for d in defenders:
		defender_power += _char_power(d)
	if defender_org_id <= 0:
		defender_power += int(war.get("guard_power", 0))
	# 守方削减攻方输出（守方战力的一半抵消攻方伤害）
	var effective: int = maxi(0, attacker_power - int(defender_power * 0.5))
	if defender_org_id <= 0:
		war["guard_hp"] = int(war.get("guard_hp", 0)) - effective
	else:
		war["array_hp"] = int(war.get("array_hp", 0)) - effective
	# 大阵反击：攻方全员受轻伤
	for a in attackers:
		if a == null or a.vital_state == null:
			continue
		a.vital_state.injury_severity = mini(100, int(a.vital_state.injury_severity) + 8)
		a.vital_state.health = maxi(1, int(a.vital_state.health) - 8)
		a.vital_state.state_version += 1
	var array_down: bool = (defender_org_id <= 0) and int(war.get("guard_hp", 0)) <= 0
	if defender_org_id > 0:
		array_down = int(war.get("array_hp", 0)) <= 0
	var deadline: int = int(war["deadline_tick"])
	if array_down:
		events.append_array(_resolve_attacker_win(world_state, war, cell_runtime_id, attacker_org_id, defender_org_id, array_loc))
		war["finished"] = true
	elif world_state.absolute_sim_tick >= deadline:
		events.append_array(_resolve_defender_win(world_state, attacker_org_id, defender_org_id, cell_runtime_id, array_loc))
		war["finished"] = true
	# S8 修复：战争结束统一关闭该格双方所有 war 任务（含无贡献/无人认领的），
	# 释放驻守成员 commitment——防 war 任务长期悬挂触发健康审计（≥24月）。
	if war.get("finished", false):
		events.append_array(_close_war_tasks(world_state, cell_runtime_id, attacker_org_id, defender_org_id))
	return events


# S8 修复：战争结束统一关闭该格双方所有 war 任务（含无贡献/无人认领的），并释放驻守成员 commitment。
func _close_war_tasks(world_state: Variant, cell_runtime_id: int, attacker_org_id: int, defender_org_id: int) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	var org_ids: Array[int] = [attacker_org_id]
	if defender_org_id > 0:
		org_ids.append(defender_org_id)
	for org_id: int in org_ids:
		var org: Variant = world_state.organizations.get_organization(org_id)
		if org == null:
			continue
		for task: RefCounted in org.tasks:
			if task.task_type != &"war_attack" and task.task_type != &"war_defend":
				continue
			if int(task.target_cell_runtime_id) != cell_runtime_id or task.status == &"closed":
				continue
			task.status = &"closed"
			task.closed_sim_tick = world_state.absolute_sim_tick
			task.last_result_code = &"war_settled"
			task.revision += 1
			for mid: int in org.member_character_runtime_ids:
				var member: Variant = world_state.characters.get_character(mid)
				if member == null or member.decision_state == null:
					continue
				for commitment: RefCounted in member.decision_state.organization_task_commitments:
					if commitment.organization_task_runtime_id == task.runtime_id and commitment.status == &"active":
						commitment.status = &"released"
						commitment.stage = &"completed"
						commitment.last_result_code = &"war_settled"
						commitment.revision += 1
	return events


func _participants_at(world_state: Variant, location_runtime_id: int, org_id: int) -> Array:
	var result: Array = []
	if org_id <= 0 or location_runtime_id <= 0:
		return result
	for rid in world_state.characters.get_runtime_ids_at_location(location_runtime_id):
		var c: Variant = world_state.characters.get_character(rid)
		if c != null and c.life_state == &"alive" and int(c.organization_runtime_id) == org_id:
			result.append(c)
	return result


func _resolve_attacker_win(world_state: Variant, war: Dictionary, cell_runtime_id: int, attacker_org_id: int, defender_org_id: int, array_loc: int) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	var cell: Variant = world_state.map_state.get_cell(cell_runtime_id)
	var attacker_org: Variant = world_state.organizations.get_organization(attacker_org_id)
	# S8 兜底：owner 变更前从所有宗门 territory 列表移除该格（防立宗/并发路径残留不一致）。
	for org_id_candidate: Variant in world_state.organizations.get_runtime_ids():
		var oc: Variant = world_state.organizations.get_organization(int(org_id_candidate))
		if oc != null and oc.territory_cell_runtime_ids.has(cell_runtime_id) and int(oc.runtime_id) != attacker_org_id:
			oc.territory_cell_runtime_ids.erase(cell_runtime_id)
	if defender_org_id > 0:
		var defender_org: Variant = world_state.organizations.get_organization(defender_org_id)
		if defender_org != null:
			defender_org.territory_cell_runtime_ids.erase(cell_runtime_id)
			events.append(_war_event("organization_territory_lost", attacker_org_id, defender_org_id, cell_runtime_id, array_loc, "territory_lost_to_siege"))
	if attacker_org != null:
		if cell_runtime_id not in attacker_org.territory_cell_runtime_ids:
			attacker_org.territory_cell_runtime_ids.append(cell_runtime_id)
		attacker_org.peak_territory_cell_count = maxi(attacker_org.peak_territory_cell_count, attacker_org.territory_cell_runtime_ids.size())
	if cell != null:
		cell.owner_organization_runtime_id = attacker_org_id
		cell.ownership_changed_sim_tick = world_state.absolute_sim_tick
	_award_contributions(world_state, war, attacker_org)
	# 保护期：按守方富有程度 3~6 月
	var protection_months: int = 3
	if defender_org_id > 0:
		var defender_org: Variant = world_state.organizations.get_organization(defender_org_id)
		if defender_org != null:
			var wealth: int = int(defender_org.resources.get("immortal_qi_units", 0)) + int(defender_org.resources.get("immortal_rice_units", 0))
			protection_months = mini(6, 3 + wealth / 200)
	world_state.territory_protection_until[str(cell_runtime_id)] = world_state.absolute_sim_tick + protection_months * MINUTES_PER_STANDARD_MONTH
	events.append(_war_event("organization_territory_gained", attacker_org_id, defender_org_id, cell_runtime_id, array_loc, "territory_won_by_siege"))
	events.append(_war_event("territory_war_won", attacker_org_id, defender_org_id, cell_runtime_id, array_loc, "siege_succeeded"))
	# S6：攻方胜——按贡献排名分档发放 war_attack 任务奖励
	events.append_array(_settle_war_rewards(world_state, war, cell_runtime_id, attacker_org_id, true, array_loc))
	return events


func _resolve_defender_win(world_state: Variant, attacker_org_id: int, defender_org_id: int, cell_runtime_id: int, array_loc: int) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	events.append(_war_event("territory_war_defended", attacker_org_id, defender_org_id, cell_runtime_id, array_loc, "siege_repelled"))
	# S6：守方胜——按守阵贡献分档发放 war_defend 任务奖励
	var war: Dictionary = world_state.territory_wars.get(str(cell_runtime_id), {})
	if not war.is_empty():
		events.append_array(_settle_war_rewards(world_state, war, cell_runtime_id, defender_org_id, false, array_loc))
	return events


func _award_contributions(world_state: Variant, war: Dictionary, attacker_org: Variant) -> void:
	if attacker_org == null:
		return
	var total_dmg: int = 0
	for v in war["participant_damage"].values():
		total_dmg += int(v)
	if total_dmg <= 0:
		return
	for key in war["participant_damage"].keys():
		var dmg: int = int(war["participant_damage"][key])
		var share: float = float(dmg) / float(total_dmg)
		attacker_org.resources["immortal_qi_units"] = int(attacker_org.resources.get("immortal_qi_units", 0)) + int(REWARD_POOL_QI * share)
		attacker_org.resources["immortal_rice_units"] = int(attacker_org.resources.get("immortal_rice_units", 0)) + int(REWARD_POOL_RICE * share)


# S6：战争任务奖励按贡献排名分档发放（攻方/守方总量级一致：仙稻 240 + 点券 24）。
# 攻方胜：war_attack 认领者按 participant_damage 排名分档——第1名 40%、第2-3名各 15%、其余按占比分 30%。
# 守方胜：war_defend 认领者（已到阵 fulfilled）平分守方池（守阵为集体行为，无个人伤害记录）。
# 贡献排序写入 war_contribution_ranking 事件（Lord Cypher 要求：战争结束有贡献比例/排序记录）。
func _settle_war_rewards(world_state: Variant, war: Dictionary, cell_runtime_id: int, reward_org_id: int, attacker_won: bool, array_loc: int) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	var reward_org: Variant = world_state.organizations.get_organization(reward_org_id)
	if reward_org == null:
		return events
	var task_type := &"war_attack" if attacker_won else &"war_defend"
	# 找该宗门的战争任务（open 任务可能已由成员认领）
	var task: Variant = null
	for candidate: RefCounted in reward_org.tasks:
		if candidate.task_type == task_type and candidate.target_cell_runtime_id == cell_runtime_id and candidate.status != &"closed":
			task = candidate
			break
	if task == null:
		return events
	# 收集参战者及其贡献
	var contributions: Array = []  # [{cid, dmg}]
	if attacker_won:
		for key: Variant in war["participant_damage"].keys():
			var dmg: int = int(war["participant_damage"][key])
			if dmg > 0:
				contributions.append({"cid": int(key), "dmg": dmg})
		contributions.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return int(a["dmg"]) > int(b["dmg"])
		)
	else:
		# 守方：战争结束时仍在驻守（commitment active 且位于大阵）的成员均分守方池。
		for member_id: int in reward_org.member_character_runtime_ids:
			var member: Variant = world_state.characters.get_character(member_id)
			if member == null or member.decision_state == null or member.life_state != &"alive":
				continue
			if int(member.organization_runtime_id) != reward_org_id:
				continue
			for commitment: RefCounted in member.decision_state.organization_task_commitments:
				if commitment.organization_task_runtime_id != task.runtime_id or commitment.status != &"active":
					continue
				if int(member.location_runtime_id) != array_loc:
					continue
				contributions.append({"cid": member_id, "dmg": 1})
				break
		contributions.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return int(a["cid"]) < int(b["cid"])
		)
	if contributions.is_empty():
		return events
	# 排名分档分配
	var total_rice := 240
	var total_token := 24
	var assignment: Dictionary = {}  # cid -> {rice, token}
	if attacker_won:
		var n := contributions.size()
		var remaining_rice := float(total_rice)
		var remaining_token := float(total_token)
		for i: int in range(n):
			var cid := int(contributions[i]["cid"])
			var rice_share := 0.0
			var token_share := 0.0
			if i == 0 and n >= 1:
				rice_share = 0.40
				token_share = 0.40
			elif i <= 2 and n >= 3:
				rice_share = 0.15
				token_share = 0.15
			else:
				# 其余按伤害占比分剩余 30%
				var total_rest_dmg := 0
				for j: int in range(3, n):
					total_rest_dmg += int(contributions[j]["dmg"])
				if total_rest_dmg > 0:
					rice_share = 0.30 * float(int(contributions[i]["dmg"])) / float(total_rest_dmg)
					token_share = 0.30 * float(int(contributions[i]["dmg"])) / float(total_rest_dmg)
			assignment[str(cid)] = {
				"rice": int(rice_share * total_rice),
				"token": int(token_share * total_token),
				"rank": i + 1,
				"contribution_ratio": _round3(float(int(contributions[i]["dmg"])) / float(maxi(1, _total_damage(war)))),
			}
	else:
		var per_rice := total_rice / maxi(1, contributions.size())
		var per_token := total_token / maxi(1, contributions.size())
		for entry: Dictionary in contributions:
			var cid := int(entry["cid"])
			assignment[str(cid)] = {"rice": per_rice, "token": per_token, "rank": 1, "contribution_ratio": _round3(1.0 / maxi(1, contributions.size()))}
	# 发放奖励
	for key: Variant in assignment.keys():
		var cid := int(key)
		var reward: Dictionary = assignment[key]
		var character: Variant = world_state.characters.get_character(cid)
		if character == null or character.life_state != &"alive":
			continue
		if int(reward["rice"]) > 0:
			character.cultivation_state.immortal_rice_units = int(character.cultivation_state.immortal_rice_units) + int(reward["rice"])
		if int(reward["token"]) > 0:
			character.cultivation_state.token_units = int(character.cultivation_state.token_units) + int(reward["token"])
		var reward_event := _war_event("war_contribution_rewarded", cid, reward_org_id, cell_runtime_id, array_loc, "war_contribution_rank_reward")
		# S8 修复：战争奖励事件必须带 token/rice 数值，供点券审计对账（发行=回笼+流通）。
		reward_event["payload"]["token_amount"] = int(reward["token"])
		reward_event["payload"]["rice_amount"] = int(reward["rice"])
		events.append(reward_event)
	# 贡献排序记录（Lord Cypher 要求：战争结束有贡献比例/排序记录）
	var ranking: Array[Dictionary] = []
	for i: int in range(contributions.size()):
		var entry: Dictionary = contributions[i]
		var cid := int(entry["cid"])
		var r: Dictionary = assignment.get(str(cid), {})
		ranking.append({
			"character_runtime_id": cid,
			"rank": int(r.get("rank", i + 1)),
			"contribution_ratio": r.get("contribution_ratio", 0.0),
			"damage": int(entry["dmg"]),
		})
	var ranking_event := _war_event("war_contribution_ranking", reward_org_id, int(war.get("defender_org_id", 0)), cell_runtime_id, array_loc, "war_contribution_ranking_recorded")
	ranking_event["payload"]["ranking"] = ranking
	ranking_event["payload"]["attacker_won"] = attacker_won
	events.append(ranking_event)
	# 关闭任务
	task.status = &"closed"
	task.closed_sim_tick = world_state.absolute_sim_tick
	task.last_result_code = &"war_settled"
	task.revision += 1
	return events


func _total_damage(war: Dictionary) -> int:
	var total := 0
	for v: Variant in war["participant_damage"].values():
		total += int(v)
	return total


func _round3(value: float) -> float:
	return float(int(value * 1000.0)) / 1000.0


# —— 内部：管理层自愿发起 ——
func _maybe_declare_wars(world_state: Variant) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	for org_id in world_state.organizations.get_runtime_ids():
		var org: Variant = world_state.organizations.get_organization(org_id)
		if org == null or org.is_dissolved():
			continue
		if org.lifecycle_status != &"active":
			continue
		var manager: Variant = world_state.characters.get_character(org.manager_character_runtime_id)
		if manager == null or manager.life_state != &"alive":
			continue
		if active_war_for_attacker(world_state, int(org_id)) != null:
			continue
		if int(org.resources.get("immortal_qi_units", 0)) < WAR_COST_QI or int(org.resources.get("immortal_rice_units", 0)) < WAR_COST_RICE:
			continue
		var roll: int = world_state.random_streams.next_int_range(STREAM, 0, 1000)
		if roll >= INITIATE_PER_1000:
			continue
		var target_cell: int = _pick_war_target(world_state, int(org_id))
		if target_cell <= 0:
			continue
		events.append_array(declare_war(world_state, int(org_id), target_cell))
	return events


func _pick_war_target(world_state: Variant, attacker_org_id: int) -> int:
	var eligible: Array[int] = []
	for cid in range(1, world_state.map_state.get_cell_count() + 1):
		var cell: Variant = world_state.map_state.get_cell(cid)
		if cell == null:
			continue
		var owner: int = int(cell.owner_organization_runtime_id)
		if owner == attacker_org_id:
			continue
		# 2026-08-14 修复覆盖：已有进行中战争（无论攻守）的格不可再宣战，
		# 否则后宣战会以 cell 为键覆盖旧战争记录，导致旧战争被无声抹掉（236/240 无结果）。
		if world_state.territory_wars != null and world_state.territory_wars.has(str(cid)):
			continue
		if world_state.territory_protection_until.has(str(cid)) and int(world_state.territory_protection_until[str(cid)]) > world_state.absolute_sim_tick:
			continue
		eligible.append(cid)
	if eligible.is_empty():
		return 0
	return eligible[world_state.random_streams.next_int_range(STREAM, 0, eligible.size())]


# —— 工具 ——
func _char_power(character: Variant) -> int:
	if character == null or character.decision_state == null or character.decision_state.personality == null:
		return 5
	var rank: int = _realm_rank(character)
	var personality: Dictionary = character.decision_state.personality.get_effective_values()
	var ambition: int = int(personality.get("ambition", 50))
	var risk: int = int(personality.get("risk_taking", 50))
	return rank * 12 + int((ambition + risk) / 20) + 5


func _realm_rank(character: Variant) -> int:
	if character == null:
		return 1
	match StringName(character.realm_definition_id):
		&"realm_qi_refining": return 2
		&"realm_foundation": return 3
		&"realm_zifu": return 4
		_: return 1


func _war_event(event_type: String, attacker_org_id: int, defender_org_id: int, cell_runtime_id: int, array_loc: int, result_code: String) -> Dictionary:
	return {
		"actor_ids": [attacker_org_id] if attacker_org_id > 0 else [],
		"event_type": event_type,
		"payload": {
			"attacker_organization_runtime_id": attacker_org_id,
			"defender_organization_runtime_id": defender_org_id,
			"cell_runtime_id": cell_runtime_id,
			"location_runtime_id": array_loc,
		},
		"priority": 30,
		"result_code": result_code,
		"target_ids": [cell_runtime_id],
	}
