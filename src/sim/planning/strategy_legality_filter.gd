class_name StrategyLegalityFilter
extends RefCounted

const SUPPORTED_PLAN_STEP_KINDS: Array[StringName] = [
	&"cultivate", &"recover", &"mentor", &"organization_support", &"move_explore", &"move_resource",
	&"gather_resource", &"maintain", &"study",
	&"attempt_challenge", &"substage_breakthrough", &"realm_breakthrough",
]


func filter(world_state: WorldState, character: Variant, candidates: Array[Dictionary]) -> Dictionary:
	var legal: Array[Dictionary] = []
	var rejected: Array[Dictionary] = []
	for candidate: Dictionary in candidates:
		var reason: StringName = &""
		if not SUPPORTED_PLAN_STEP_KINDS.has(StringName(candidate["plan_step_kind"])):
			reason = &"unsupported_plan_step_kind"
		elif bool(candidate["requires_organization"]) and character.organization_runtime_id <= 0:
			reason = &"organization_membership_required"
		elif StringName(candidate["plan_step_kind"]) == &"substage_breakthrough":
			if character.cultivation_state.substage_index >= 3:
				reason = &"substage_target_invalid"
			elif character.cultivation_state.progress_to_next_realm < _substage_required(character.cultivation_state.substage_index):
				reason = &"cultivation_progress_insufficient"
			elif not _owns_item(world_state, character, &"item_breakthrough_pill"):
				reason = &"breakthrough_material_missing"
			elif character.vital_state.health < 60:
				reason = &"health_insufficient"
			elif not _at_org_base(world_state, character):
				reason = &"not_at_org_base"
		elif StringName(candidate["plan_step_kind"]) == &"realm_breakthrough":
			if character.cultivation_state.substage_index != 3:
				reason = &"substage_not_late"
			elif character.cultivation_state.progress_to_next_realm < 8000:
				reason = &"realm_progress_insufficient"
			elif not _owns_item(world_state, character, &"item_realm_core"):
				reason = &"breakthrough_material_missing"
			elif character.vital_state.health < 80:
				reason = &"health_insufficient"
			elif not _at_org_base(world_state, character):
				reason = &"not_at_org_base"
		if reason.is_empty():
			legal.append(candidate.duplicate(true))
		else:
			rejected.append({
				"reason_code": String(reason),
				"strategy_id": String(candidate["strategy_id"]),
			})
	return {"legal": legal, "rejected": rejected}


func _owns_item(world_state: WorldState, character: Variant, definition_id: StringName) -> bool:
	if world_state == null or world_state.items == null:
		return false
	for item: Variant in world_state.items.get_items_owned_by(character.runtime_id):
		if item.definition_id == definition_id:
			return true
	return false


func _at_org_base(world_state: WorldState, character: Variant) -> bool:
	if character.organization_runtime_id <= 0:
		return false
	var organization: Variant = world_state.organizations.get_organization(character.organization_runtime_id)
	return organization != null and character.location_runtime_id == organization.base_location_runtime_id


func _substage_required(substage_index: int) -> int:
	return 1500 if substage_index == 1 else 3000
