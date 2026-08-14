class_name OrganizationTaskState
extends RefCounted

const ALLOWED_PUBLICATION_MODES: Array[StringName] = [&"assigned", &"open_recruitment"]
const ALLOWED_SCOPES: Array[StringName] = [&"single", &"collective"]
const ALLOWED_STATUSES: Array[StringName] = [
	&"draft", &"published", &"delivered", &"responding", &"in_progress",
	&"completed", &"partially_completed", &"failed", &"cancelled", &"evaluated", &"closed",
]

var runtime_id: int = 0
var organization_runtime_id: int = 0
var source_decision_runtime_id: int = 0
var parent_task_runtime_id: int = 0
var template_id: StringName = &""
var task_type: StringName = &""
var publication_mode: StringName = &"assigned"
var task_scope: StringName = &"single"
var publisher_character_runtime_id: int = 0
var publisher_appointment_runtime_id: int = 0
var permission_basis_ids: Array[StringName] = []
var objective_code: StringName = &""
var target_item_runtime_id: int = 0
var target_character_runtime_id: int = 0
var source_location_runtime_id: int = 0
var target_location_runtime_id: int = 0
var target_cell_runtime_id: int = 0
var authorized_reservation_runtime_ids: Array[int] = []
var participant_slot_runtime_ids: Array[int] = []
var required_slot_count: int = 1
var coordinator_character_runtime_id: int = 0
var base_merit_value: int = 0
var base_contribution_points: int = 0
var reward_rice: int = 0  # 3C：任务仙稻报酬（转移支付，发布时按模板档位从配额表写入）
var token_reward: int = 0  # 批次4 / 4A：任务点券奖励（发行端，发布时从配额表写入；只随任务完成发行）
var quota_tier: StringName = &""  # 3C：模板配额档位（low/medium/high）
var outcome_rule_id: StringName = &""
var responsibility_rule_id: StringName = &""
var created_sim_tick: int = 0
var published_sim_tick: int = -1
var delivered_sim_tick: int = -1
var deadline_sim_tick: int = -1
var closed_sim_tick: int = -1
var status: StringName = &"draft"
var revision: int = 1
var last_result_code: StringName = &""
var outcome_evaluation: Dictionary = {}
var responsibility_evaluation: Dictionary = {}
var account_entry_runtime_ids: Array[int] = []


func is_open() -> bool:
	return status in [&"draft", &"published", &"delivered", &"responding", &"in_progress"]


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	# 战争任务（war_attack/war_defend）由战争服务直接发布，无来源决议；其余任务须有决议。
	var is_war_task: bool = task_type == &"war_attack" or task_type == &"war_defend"
	if runtime_id <= 0 or organization_runtime_id <= 0:
		errors.append("%s任务身份或宗门非法。" % context)
	elif not is_war_task and source_decision_runtime_id <= 0:
		errors.append("%s任务必须引用来源决议。" % context)
	if template_id.is_empty() or task_type.is_empty() or objective_code.is_empty():
		errors.append("%s任务模板、类型或目标不得为空。" % context)
	if not ALLOWED_PUBLICATION_MODES.has(publication_mode) or not ALLOWED_SCOPES.has(task_scope):
		errors.append("%s任务发布方式或范围非法。" % context)
	if publisher_character_runtime_id <= 0 or publisher_appointment_runtime_id <= 0 or permission_basis_ids.is_empty():
		errors.append("%s任务必须引用真实发布者、任职和权限。" % context)
	# 招募任务（recruit_disciple）无物品预留，改为要求目标散修与起止地点。
	if task_type == &"recruit_disciple":
		if target_character_runtime_id <= 0 or source_location_runtime_id <= 0 or target_location_runtime_id <= 0:
			errors.append("%s招募任务必须引用真实目标散修与起止地点。" % context)
	elif is_war_task:
		# 战争任务无物品，目标为大阵地点（target_location_runtime_id=array_location）。
		if target_location_runtime_id <= 0:
			errors.append("%s战争任务必须引用大阵地点。" % context)
	else:
		if target_item_runtime_id <= 0 or source_location_runtime_id <= 0 or target_location_runtime_id <= 0:
			errors.append("%s任务必须引用真实目标物品和起止地点。" % context)
	if task_type == &"territory_establishment" and target_cell_runtime_id <= 0:
		errors.append("%s领地建立任务必须引用目标格。" % context)
	if task_type == &"war_attack" or task_type == &"war_defend":
		if target_cell_runtime_id <= 0:
			errors.append("%s战争任务必须引用目标格。" % context)
	# 战争任务无资源预留（开放招募自愿参战）；其余任务须有授权预留与参与席位。
	if not is_war_task and (authorized_reservation_runtime_ids.is_empty() or participant_slot_runtime_ids.is_empty() or required_slot_count <= 0):
		errors.append("%s任务必须引用授权预留与参与席位。" % context)
	if base_merit_value < 0 or base_contribution_points < 0 or outcome_rule_id.is_empty() or responsibility_rule_id.is_empty():
		errors.append("%s任务奖励或评价规则非法。" % context)
	if created_sim_tick < 0 or deadline_sim_tick < created_sim_tick:
		errors.append("%s任务创建或截止时刻非法。" % context)
	if not ALLOWED_STATUSES.has(status) or revision <= 0:
		errors.append("%s任务状态或修订号非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	var permissions: Array[String] = []
	for permission_id: StringName in permission_basis_ids:
		permissions.append(String(permission_id))
	permissions.sort()
	var reservation_ids := authorized_reservation_runtime_ids.duplicate()
	reservation_ids.sort()
	var slot_ids := participant_slot_runtime_ids.duplicate()
	slot_ids.sort()
	var account_ids := account_entry_runtime_ids.duplicate()
	account_ids.sort()
	return {
		"account_entry_runtime_ids": account_ids,
		"authorized_reservation_runtime_ids": reservation_ids,
		"base_contribution_points": base_contribution_points,
		"base_merit_value": base_merit_value,
		"closed_sim_tick": closed_sim_tick,
		"coordinator_character_runtime_id": coordinator_character_runtime_id,
		"created_sim_tick": created_sim_tick,
		"deadline_sim_tick": deadline_sim_tick,
		"delivered_sim_tick": delivered_sim_tick,
		"last_result_code": String(last_result_code),
		"objective_code": String(objective_code),
		"outcome_evaluation": outcome_evaluation.duplicate(true),
		"organization_runtime_id": organization_runtime_id,
		"outcome_rule_id": String(outcome_rule_id),
		"parent_task_runtime_id": parent_task_runtime_id,
		"participant_slot_runtime_ids": slot_ids,
		"permission_basis_ids": permissions,
		"publication_mode": String(publication_mode),
		"published_sim_tick": published_sim_tick,
		"publisher_appointment_runtime_id": publisher_appointment_runtime_id,
		"publisher_character_runtime_id": publisher_character_runtime_id,
		"quota_tier": String(quota_tier),
		"required_slot_count": required_slot_count,
		"responsibility_rule_id": String(responsibility_rule_id),
		"responsibility_evaluation": responsibility_evaluation.duplicate(true),
		"revision": revision,
		"reward_rice": reward_rice,
		"runtime_id": runtime_id,
		"source_decision_runtime_id": source_decision_runtime_id,
		"source_location_runtime_id": source_location_runtime_id,
		"status": String(status),
		"target_item_runtime_id": target_item_runtime_id,
		"target_cell_runtime_id": target_cell_runtime_id,
		"target_location_runtime_id": target_location_runtime_id,
		"task_scope": String(task_scope),
		"task_type": String(task_type),
		"template_id": String(template_id),
		"token_reward": token_reward,
		"target_character_runtime_id": target_character_runtime_id,
	}
