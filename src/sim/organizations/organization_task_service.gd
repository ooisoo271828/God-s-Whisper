class_name OrganizationTaskService
extends RefCounted

const TEMPLATE_FILE_ID: StringName = &"organization_task_templates"
const QUOTA_FILE_ID: StringName = &"organization_task_quotas"
const QUOTA_TIER_ORDER: Array[StringName] = [&"low", &"medium", &"high"]
const TASK_SCRIPT := preload("res://src/sim/state/organizations/organization_task_state.gd")
const SLOT_SCRIPT := preload("res://src/sim/state/organizations/organization_task_participant_slot_state.gd")
const AUTHORITY_SCRIPT := preload("res://src/sim/organizations/organization_authority_service.gd")

var _templates: Dictionary = {}
var _quotas: Dictionary = {}  # quota_tier -> {quota_per_cell_permille, reward_rice_per_task, token_per_task}
var _authority: RefCounted
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	_authority = AUTHORITY_SCRIPT.new(catalog)
	_errors.append_array(_authority.get_errors())
	if catalog == null:
		_errors.append("宗门任务服务缺少配置目录。")
		return
	for row: Dictionary in catalog.get_csv_rows(QUOTA_FILE_ID):
		var quota_tier := StringName(row["quota_tier"])
		_quotas[quota_tier] = {
			"quota_per_cell_permille": int(row["quota_per_cell_permille"]),
			"reward_rice_per_task": int(row["reward_rice_per_task"]),
			"token_per_task": int(row["token_per_task"]),
		}
	for quota_tier: StringName in QUOTA_TIER_ORDER:
		if not _quotas.has(quota_tier):
			_errors.append("宗门任务配额表缺少档位%s。" % quota_tier)
	for row: Dictionary in catalog.get_csv_rows(TEMPLATE_FILE_ID):
		_register_template(row)
	# 2026-08-14 S2：转运任务模板已弃置（需求源已死，20 年 0 发布），校验随之移除。


func get_errors() -> Array[String]:
	return _errors.duplicate()


func process_organization(world_state: WorldState, organization: Variant) -> Dictionary:
	_sync_quota_quarter(world_state, organization)
	expire_due_tasks(world_state, organization)
	var published_task_ids: Array[int] = []
	var delivery_character_ids_by_task: Dictionary = {}
	var rejection_reasons: Array[String] = []
	var errors: Array[String] = []
	var decisions: Array = organization.decisions.duplicate()
	decisions.sort_custom(func(left: RefCounted, right: RefCounted) -> bool: return left.runtime_id < right.runtime_id)
	for decision: RefCounted in decisions:
		if decision.status != &"active" or _open_task_for_decision(organization, decision.runtime_id) != null:
			continue
		var template_id := _template_id_for_decision(decision.decision_type)
		if template_id.is_empty():
			continue
		var result := publish_task_for_decision(
			world_state,
			organization,
			decision,
			template_id,
			organization.manager_character_runtime_id
		)
		errors.append_array(result.get("errors", []))
		if bool(result.get("published", false)):
			var task_runtime_id := int(result["task_runtime_id"])
			published_task_ids.append(task_runtime_id)
			delivery_character_ids_by_task[str(task_runtime_id)] = result.get("delivered_character_runtime_ids", []).duplicate()
			break
		for raw_reason: Variant in result.get("rejection_reasons", []):
			var reason := String(raw_reason)
			if not rejection_reasons.has(reason):
				rejection_reasons.append(reason)
	rejection_reasons.sort()
	organization.last_task_review = {
		"delivery_character_ids_by_task": delivery_character_ids_by_task.duplicate(true),
		"published_task_runtime_ids": published_task_ids.duplicate(),
		"rejection_reasons": rejection_reasons,
		"reviewed_sim_tick": world_state.absolute_sim_tick,
	}
	return {"published_task_ids": published_task_ids, "delivery_character_ids_by_task": delivery_character_ids_by_task, "errors": errors}


func publish_task_for_decision(world_state: WorldState, organization: Variant, decision: Variant, template_id: StringName, requested_actor_runtime_id: int, publication_mode_override: StringName = &"") -> Dictionary:
	if world_state == null or organization == null or decision == null:
		return _rejected("invalid_task_source")
	if decision.organization_runtime_id != organization.runtime_id or decision.status != &"active":
		return _rejected("decision_not_active")
	if _open_task_for_decision(organization, decision.runtime_id) != null:
		return _rejected("decision_already_has_open_task")
	var definition: Dictionary = _templates.get(template_id, {})
	if definition.is_empty() or StringName(definition["source_decision_type"]) != decision.decision_type:
		return _rejected("unsupported_task_template")
	var required_permissions: Array[StringName] = definition["required_permission_ids"]
	var authority_result := _find_authorized_appointment(world_state, organization, requested_actor_runtime_id, required_permissions)
	if authority_result.is_empty():
		return _rejected("authorized_publisher_unavailable")
	var reservation_result := _resolve_active_reservations(world_state, organization, decision)
	if not bool(reservation_result.get("valid", false)):
		return _rejected(String(reservation_result.get("reason", "authorized_reservation_invalid")))
	var publication_mode := StringName(definition["default_publication_mode"]) if publication_mode_override.is_empty() else publication_mode_override
	if not TASK_SCRIPT.ALLOWED_PUBLICATION_MODES.has(publication_mode):
		return _rejected("unsupported_publication_mode")
	var eligible_character_ids := _eligible_characters(world_state, organization, publication_mode, int(reservation_result["reserved_character_runtime_id"]))
	if eligible_character_ids.is_empty():
		return _rejected("no_legal_task_candidate")
	var is_recruit: bool = decision.decision_type == &"recruit_disciple"
	var item: Variant = null
	var target_character_runtime_id: int = 0
	var source_location_runtime_id: int = 0
	var target_location_runtime_id: int = organization.base_location_runtime_id
	if is_recruit:
		# 招募目标 = 来源议题命名的目标散修；需存活且仍为在世散修方可游说。
		var issue: Variant = world_state.organizations.get_issue(decision.source_issue_runtime_id)
		if issue == null:
			return _rejected("recruit_issue_missing")
		var tchar: Variant = world_state.characters.get_character(int(issue.subject_runtime_id))
		if tchar == null or tchar.life_state != &"alive" or int(tchar.organization_runtime_id) != 0:
			return _rejected("recruit_target_unavailable")
		target_character_runtime_id = tchar.runtime_id
		source_location_runtime_id = int(tchar.location_runtime_id)
	else:
		item = world_state.items.get_item(int(reservation_result["item_runtime_id"]))
		if item == null or item.location_runtime_id <= 0:
			return _rejected("task_item_location_missing")
		source_location_runtime_id = item.location_runtime_id
	var quota_tier := StringName(definition.get("quota_tier", &""))
	var quota: Dictionary = _quotas.get(quota_tier, {})
	if quota.is_empty():
		return _rejected("unknown_task_quota_tier")
	if not _quota_available(organization, quota_tier, quota):
		return _rejected("task_quota_exceeded_%s" % String(quota_tier))

	var task := TASK_SCRIPT.new()
	task.runtime_id = world_state.allocate_runtime_id()
	task.organization_runtime_id = organization.runtime_id
	task.source_decision_runtime_id = decision.runtime_id
	task.template_id = template_id
	task.task_type = StringName(definition["task_type"])
	task.publication_mode = publication_mode
	task.task_scope = StringName(definition["task_scope"])
	task.publisher_character_runtime_id = int(authority_result["character_runtime_id"])
	task.publisher_appointment_runtime_id = int(authority_result["appointment_runtime_id"])
	task.permission_basis_ids.assign(required_permissions)
	task.objective_code = StringName(definition["objective_code"])
	task.target_item_runtime_id = item.runtime_id if item != null else 0
	task.target_character_runtime_id = target_character_runtime_id
	task.source_location_runtime_id = source_location_runtime_id
	task.target_location_runtime_id = target_location_runtime_id
	task.authorized_reservation_runtime_ids.assign(reservation_result["authorized_reservation_runtime_ids"])
	task.required_slot_count = int(definition["required_slot_count"])
	task.base_merit_value = int(definition["base_merit_value"])
	task.base_contribution_points = int(definition["base_contribution_points"])
	task.outcome_rule_id = StringName(definition["outcome_rule_id"])
	task.responsibility_rule_id = StringName(definition["responsibility_rule_id"])
	task.quota_tier = quota_tier
	task.reward_rice = int(quota.get("reward_rice_per_task", 0))
	task.token_reward = int(quota.get("token_per_task", 0))
	task.created_sim_tick = world_state.absolute_sim_tick
	task.published_sim_tick = world_state.absolute_sim_tick
	task.delivered_sim_tick = world_state.absolute_sim_tick
	task.deadline_sim_tick = decision.deadline_sim_tick
	task.status = &"delivered"
	task.revision = 3
	task.last_result_code = &"task_published_and_delivered"

	var slot := SLOT_SCRIPT.new()
	slot.runtime_id = world_state.allocate_runtime_id()
	slot.organization_runtime_id = organization.runtime_id
	slot.task_runtime_id = task.runtime_id
	slot.role_id = StringName(definition["slot_role_id"])
	slot.publication_mode = publication_mode
	slot.assigned_character_runtime_id = eligible_character_ids[0] if publication_mode == &"assigned" else 0
	slot.eligible_character_runtime_ids.assign(eligible_character_ids)
	slot.delivered_character_runtime_ids.assign(eligible_character_ids)
	slot.status = &"delivered"
	slot.created_sim_tick = world_state.absolute_sim_tick
	slot.delivered_sim_tick = world_state.absolute_sim_tick
	slot.revision = 2
	slot.last_result_code = &"task_notice_delivered"
	task.participant_slot_runtime_ids.append(slot.runtime_id)

	var validation_errors: Array[String] = task.validate("宗门%d" % organization.runtime_id)
	validation_errors.append_array(slot.validate("宗门%d" % organization.runtime_id))
	if not validation_errors.is_empty():
		return {"published": false, "task_runtime_id": 0, "errors": validation_errors, "rejection_reasons": [] as Array[String]}
	if not world_state.organizations.add_task(organization.runtime_id, task):
		return {"published": false, "task_runtime_id": 0, "errors": ["宗门任务加入权威集合失败。"], "rejection_reasons": [] as Array[String]}
	if not world_state.organizations.add_task_slot(organization.runtime_id, slot):
		return {"published": false, "task_runtime_id": task.runtime_id, "errors": ["宗门任务席位加入权威集合失败。"], "rejection_reasons": [] as Array[String]}
	var usage_key := String(quota_tier)
	organization.task_quota_usage[usage_key] = int(organization.task_quota_usage.get(usage_key, 0)) + 1
	return {
		"delivered_character_runtime_ids": eligible_character_ids,
		"errors": [] as Array[String],
		"published": true,
		"rejection_reasons": [] as Array[String],
		"task_runtime_id": task.runtime_id,
	}


func _resolve_active_reservations(world_state: WorldState, organization: Variant, decision: Variant) -> Dictionary:
	var authorized_ids: Array[int] = []
	var reserved_character_runtime_id := 0
	var item_runtime_id := 0
	var has_budget := false
	var has_item_reservation := false
	for reservation_runtime_id: int in decision.reservation_runtime_ids:
		var reservation: Variant = world_state.organizations.get_reservation(reservation_runtime_id)
		if reservation == null or reservation.organization_runtime_id != organization.runtime_id:
			return {"valid": false, "reason": "authorized_reservation_missing"}
		if reservation.reservation_kind == &"management_time":
			continue
		if reservation.status != &"active":
			return {"valid": false, "reason": "%s_reservation_inactive" % String(reservation.reservation_kind)}
		authorized_ids.append(reservation.runtime_id)
		if reservation.reservation_kind == &"character_slot":
			reserved_character_runtime_id = reservation.subject_runtime_id
		elif reservation.reservation_kind == &"item_exclusive":
			item_runtime_id = reservation.subject_runtime_id
			has_item_reservation = true
		elif reservation.reservation_kind == &"budget_amount":
			has_budget = true
	authorized_ids.sort()
	if reserved_character_runtime_id <= 0 or not has_budget:
		return {"valid": false, "reason": "required_task_reservation_missing"}
	# 转运任务需要物品预留；招募任务无物品预留（has_item_reservation==false 时跳过物品校验）。
	if has_item_reservation and item_runtime_id <= 0:
		return {"valid": false, "reason": "required_task_reservation_missing"}
	return {
		"authorized_reservation_runtime_ids": authorized_ids,
		"item_runtime_id": item_runtime_id,
		"reserved_character_runtime_id": reserved_character_runtime_id,
		"valid": true,
	}


func _eligible_characters(world_state: WorldState, organization: Variant, publication_mode: StringName, reserved_character_runtime_id: int) -> Array[int]:
	var result: Array[int] = []
	if publication_mode == &"assigned":
		var reserved_character: Variant = world_state.characters.get_character(reserved_character_runtime_id)
		if reserved_character != null and reserved_character.life_state == &"alive" and reserved_character.organization_runtime_id == organization.runtime_id:
			result.append(reserved_character_runtime_id)
		return result
	for character_runtime_id: int in organization.member_character_runtime_ids:
		var character: Variant = world_state.characters.get_character(character_runtime_id)
		if character != null and character.life_state == &"alive":
			result.append(character_runtime_id)
	result.sort()
	return result


func _find_authorized_appointment(world_state: WorldState, organization: Variant, preferred_character_runtime_id: int, required_permissions: Array[StringName]) -> Dictionary:
	var appointments: Array = organization.position_appointments.duplicate()
	appointments.sort_custom(func(left: RefCounted, right: RefCounted) -> bool: return left.runtime_id < right.runtime_id)
	for appointment: RefCounted in appointments:
		if appointment.status != &"active" or appointment.holder_character_runtime_id != preferred_character_runtime_id:
			continue
		var character: Variant = world_state.characters.get_character(appointment.holder_character_runtime_id)
		if character == null or character.life_state != &"alive" or character.organization_runtime_id != organization.runtime_id:
			continue
		var allowed := true
		for permission_id: StringName in required_permissions:
			if not _authority.get_permission_ids(appointment.position_definition_id).has(permission_id):
				allowed = false
				break
		if allowed:
			return {"appointment_runtime_id": appointment.runtime_id, "character_runtime_id": character.runtime_id}
	return {}


func _open_task_for_decision(organization: Variant, decision_runtime_id: int) -> Variant:
	for task: RefCounted in organization.tasks:
		if task.source_decision_runtime_id == decision_runtime_id and task.is_open():
			return task
	return null


# 任务自愈：① 招募任务目标已不可用（死亡/入宗）→ 立即失败；
# ② 执行者失效（in_progress 任务的承诺归属者死亡/离宗）→ 立即失败；
# ③ in_progress 任务无进展超时（age≥24 标准月，与审计 LONG_RUNNING 阈值对齐）→ 失败；
# ④ 开放任务超过 deadline 仍未完成 → 失败。均释放相关席位与成员承诺，避免悬挂任务堆积触发健康审计。
func expire_due_tasks(world_state: WorldState, organization: Variant) -> void:
	if world_state == null or organization == null:
		return
	const STALLED_THRESHOLD_TICKS: int = 24 * 30 * 1440
	for task: RefCounted in organization.tasks:
		if not task.is_open():
			continue
		# S5：战争任务（war_attack/war_defend）生命周期由战争结算管理（territory_war_service._settle_war_rewards），
		# 不走常规到期自愈——成员驻守大阵期间任务保持 open，战争结束统一关闭。
		if task.task_type == &"war_attack" or task.task_type == &"war_defend":
			continue
		var result_code: StringName = &""
		if task.task_type == &"recruit_disciple":
			var tchar: Variant = world_state.characters.get_character(task.target_character_runtime_id)
			if tchar == null or tchar.life_state != &"alive" or int(tchar.organization_runtime_id) != 0:
				result_code = &"recruit_target_no_longer_available"
		if result_code.is_empty() and task.status == &"in_progress":
			var executor_valid := false
			for character_runtime_id: int in organization.member_character_runtime_ids:
				var c: Variant = world_state.characters.get_character(character_runtime_id)
				if c == null or c.decision_state == null or c.life_state != &"alive" or int(c.organization_runtime_id) != organization.runtime_id:
					continue
				for commitment: RefCounted in c.decision_state.organization_task_commitments:
					if commitment.organization_task_runtime_id == task.runtime_id and commitment.status == &"active":
						executor_valid = true
						break
				if executor_valid:
					break
			if not executor_valid:
				result_code = &"task_executor_no_longer_available"
		if result_code.is_empty() and task.status == &"in_progress" \
				and world_state.absolute_sim_tick - task.created_sim_tick >= STALLED_THRESHOLD_TICKS:
			result_code = &"task_stalled_overdue"
		if result_code.is_empty():
			if task.deadline_sim_tick <= 0 or world_state.absolute_sim_tick <= task.deadline_sim_tick:
				continue
			result_code = &"task_deadline_expired"
		task.status = &"failed"
		task.last_result_code = result_code
		task.closed_sim_tick = world_state.absolute_sim_tick
		task.revision += 1
		for slot: RefCounted in organization.task_participant_slots:
			if slot.task_runtime_id == task.runtime_id and slot.status in [&"delivered", &"claimed"]:
				slot.status = &"closed"
				slot.last_result_code = result_code
				slot.revision += 1
		for character_runtime_id: int in organization.member_character_runtime_ids:
			var c: Variant = world_state.characters.get_character(character_runtime_id)
			if c == null or c.decision_state == null:
				continue
			for commitment: RefCounted in c.decision_state.organization_task_commitments:
				if commitment.organization_task_runtime_id == task.runtime_id and commitment.status == &"active":
					commitment.status = &"released"
					commitment.last_result_code = result_code
					commitment.revision += 1


# 按决议类型选择对应任务模板（转运→转运模板，招募→招募模板）。无匹配则空。
func _template_id_for_decision(decision_type: StringName) -> StringName:
	for tid: StringName in _templates.keys():
		if _templates[tid]["source_decision_type"] == decision_type:
			return tid
	return &""


# 3C 任务配额：按季度标识同步已用计数。跨季（month_index/3 变化）清零，
# 同季内保持不变（存读档后任务配额不被重复计数）。
func _sync_quota_quarter(world_state: WorldState, organization: Variant) -> void:
	var quarter_key := "q%d" % int(world_state.flow_state.month_index / 3)
	if organization.task_quota_quarter_key != quarter_key:
		organization.task_quota_quarter_key = quarter_key
		organization.task_quota_usage = {}


# 3C 任务配额：本季已发布数 < 上限 才可发布。
# 上限 = ceil(领地块数 × 每格配额 permille / 1000)，整数运算（数模锚点 0.5/0.2/0.1 ×1000）。
func _quota_available(organization: Variant, quota_tier: StringName, quota: Dictionary) -> bool:
	var cells: int = organization.territory_cell_runtime_ids.size()
	var permille: int = int(quota.get("quota_per_cell_permille", 0))
	var capacity: int = (cells * permille + 999) / 1000
	var used: int = int(organization.task_quota_usage.get(String(quota_tier), 0))
	return used < capacity


func _rejected(reason: String) -> Dictionary:
	return {"published": false, "task_runtime_id": 0, "errors": [] as Array[String], "rejection_reasons": [reason]}


func _register_template(row: Dictionary) -> void:
	var template_id := StringName(String(row.get("template_id", "")))
	if template_id.is_empty() or _templates.has(template_id):
		_errors.append("宗门任务模板ID为空或重复：%s。" % template_id)
		return
	var permissions: Array[StringName] = []
	var permission_strings := String(row.get("required_permission_ids", "")).split("|", false)
	var sorted_permissions := permission_strings.duplicate()
	sorted_permissions.sort()
	if permission_strings != sorted_permissions:
		_errors.append("宗门任务模板%s权限必须稳定排序。" % template_id)
	for raw_permission: String in permission_strings:
		var permission_id := StringName(raw_permission)
		if not AUTHORITY_SCRIPT.ALLOWED_PERMISSION_IDS.has(permission_id) or permissions.has(permission_id):
			_errors.append("宗门任务模板%s包含未知或重复权限%s。" % [template_id, permission_id])
		else:
			permissions.append(permission_id)
	var quota_tier := StringName(String(row.get("quota_tier", "")))
	if not _quotas.has(quota_tier):
		_errors.append("宗门任务模板%s的配额档位%s未知。" % [template_id, quota_tier])
	_templates[template_id] = {
		"base_contribution_points": int(row.get("base_contribution_points", 0)),
		"base_merit_value": int(row.get("base_merit_value", 0)),
		"default_publication_mode": StringName(String(row.get("default_publication_mode", ""))),
		"display_name": String(row.get("display_name", "")),
		"objective_code": StringName(String(row.get("objective_code", ""))),
		"outcome_rule_id": StringName(String(row.get("outcome_rule_id", ""))),
		"quota_tier": quota_tier,
		"required_permission_ids": permissions,
		"required_slot_count": int(row.get("required_slot_count", 0)),
		"responsibility_rule_id": StringName(String(row.get("responsibility_rule_id", ""))),
		"slot_role_id": StringName(String(row.get("slot_role_id", ""))),
		"source_decision_type": StringName(String(row.get("source_decision_type", ""))),
		"task_scope": StringName(String(row.get("task_scope", ""))),
		"task_type": StringName(String(row.get("task_type", ""))),
		"template_id": template_id,
	}
