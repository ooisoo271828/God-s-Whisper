class_name WageSettlementService
extends RefCounted

# 批次3 / 3B：宗门季度工资结算。
# 经济闭环口径：工资从宗门仙稻池（organization.resources["immortal_rice_units"]）转移支付给成员
# cultivation_state.immortal_rice_units，与已落地的“消耗侧”（修炼扣稻 / 采集回补）对扣成完整循环。
# 档位来源：成员 tier = 其有效职位映射到的 tier_id（organization_position_definitions.tier_id），
# 无职位者默认 l0（外门弟子）。工资额来自 member_tiers.quarterly_salary_rice。
# 欠薪：宗门池不足时按稳定顺序比例降发，记录 deferred_wage_rice 台账与事件，绝不出现负数。

const TIER_ORDER: Array[StringName] = [&"l0", &"l1", &"l2", &"l3", &"l4"]
const DEFAULT_TIER: StringName = &"l0"

var _tier_salary: Dictionary = {}      # tier_id -> quarterly_salary_rice
var _position_tier: Dictionary = {}    # position_id -> tier_id
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	for row: Dictionary in catalog.get_csv_rows(&"member_tiers"):
		var tier_id := StringName(row["tier_id"])
		_tier_salary[tier_id] = int(row["quarterly_salary_rice"])
	for row: Dictionary in catalog.get_csv_rows(&"organization_position_definitions"):
		var pid := StringName(row["position_id"])
		_position_tier[pid] = StringName(String(row.get("tier_id", String(DEFAULT_TIER))))
	for tier: StringName in TIER_ORDER:
		if not _tier_salary.has(tier):
			_errors.append("宗门工资表缺少档位%s的季度工资。" % tier)


func get_errors() -> Array[String]:
	return _errors.duplicate()


func settle_quarter(world_state: WorldState) -> Dictionary:
	var errors: Array[String] = []
	var event_specs: Array[Dictionary] = []
	for organization_runtime_id: int in world_state.organizations.get_runtime_ids():
		var organization: Variant = world_state.organizations.get_organization(organization_runtime_id)
		var result: Dictionary = _settle_for_organization(world_state, organization)
		errors.append_array(result.get("errors", []))
		event_specs.append_array(result.get("event_specs", []))
	return {"errors": errors, "event_specs": event_specs}


func _settle_for_organization(world_state: WorldState, organization: Variant) -> Dictionary:
	var errors: Array[String] = []
	var event_specs: Array[Dictionary] = []
	var member_ids: Array[int] = []
	for mid: int in organization.member_character_runtime_ids:
		var ch: Variant = world_state.characters.get_character(mid)
		if ch != null and ch.life_state == &"alive":
			member_ids.append(mid)
	member_ids.sort()
	var wages: Dictionary = {}
	var total: int = 0
	for mid: int in member_ids:
		var tier := _resolve_tier(organization, mid)
		var w: int = int(_tier_salary.get(tier, _tier_salary.get(DEFAULT_TIER, 0)))
		wages[mid] = w
		total += w
	var pool: int = int(organization.resources.get("immortal_rice_units", 0))
	var paid: Dictionary = {}
	if member_ids.is_empty() or total <= pool:
		for mid: int in member_ids:
			paid[mid] = int(wages.get(mid, 0))
	else:
		var ratio: float = float(pool) / float(total)
		var distributed: int = 0
		for mid: int in member_ids:
			var p: int = int(floor(float(wages.get(mid, 0)) * ratio))
			paid[mid] = p
			distributed += p
		var leftover: int = pool - distributed
		var guard: int = 0
		var max_iter: int = maxi(1, member_ids.size() * (total + 1))
		while leftover > 0 and guard < max_iter:
			guard += 1
			var mid: int = member_ids[guard % member_ids.size()]
			if int(paid.get(mid, 0)) < int(wages.get(mid, 0)):
				paid[mid] = int(paid.get(mid, 0)) + 1
				leftover -= 1
			if _all_paid_full(paid, wages, member_ids):
				break
	var paid_total: int = 0
	for mid: int in member_ids:
		var p: int = int(paid.get(mid, 0))
		paid_total += p
		var ch: Variant = world_state.characters.get_character(mid)
		if ch != null:
			ch.cultivation_state.immortal_rice_units = int(ch.cultivation_state.immortal_rice_units) + p
		var owed: int = int(wages.get(mid, 0)) - p
		if owed > 0:
			organization.resources["deferred_wage_rice"] = int(organization.resources.get("deferred_wage_rice", 0)) + owed
			event_specs.append({
				"actor_ids": [mid],
				"event_type": "organization_wage_deferred",
				"payload": {"organization_runtime_id": organization.runtime_id, "character_runtime_id": mid, "owed_rice": owed, "full_rice": int(wages.get(mid, 0))},
				"priority": 44,
				"result_code": "wage_deferred_insufficient_pool",
				"target_ids": [organization.runtime_id, mid],
			})
		else:
			event_specs.append({
				"actor_ids": [mid],
				"event_type": "organization_wage_paid",
				"payload": {"organization_runtime_id": organization.runtime_id, "character_runtime_id": mid, "paid_rice": p, "tier": String(_resolve_tier(organization, mid))},
				"priority": 44,
				"result_code": "wage_paid",
				"target_ids": [organization.runtime_id, mid],
			})
	organization.resources["immortal_rice_units"] = int(organization.resources.get("immortal_rice_units", 0)) - paid_total
	if int(organization.resources.get("immortal_rice_units", 0)) < 0:
		organization.resources["immortal_rice_units"] = 0
	return {"errors": errors, "event_specs": event_specs}


func _resolve_tier(organization: Variant, character_runtime_id: int) -> StringName:
	for appointment: Variant in organization.position_appointments:
		if appointment.holder_character_runtime_id == character_runtime_id and appointment.status == &"active":
			return StringName(_position_tier.get(appointment.position_definition_id, DEFAULT_TIER))
	return DEFAULT_TIER


func _all_paid_full(paid: Dictionary, wages: Dictionary, member_ids: Array[int]) -> bool:
	for mid: int in member_ids:
		if int(paid.get(mid, 0)) < int(wages.get(mid, 0)):
			return false
	return true
