class_name StrategyLegalityFilter
extends RefCounted

const SUPPORTED_PLAN_STEP_KINDS: Array[StringName] = [
	&"cultivate", &"recover", &"mentor", &"organization_support", &"move_explore", &"move_resource",
	&"gather_resource", &"maintain", &"study",
	&"attempt_challenge", &"substage_breakthrough", &"realm_breakthrough", &"study_technique", &"move_base",
	&"move_hunt",
]

var _chapter_technique: Dictionary = {}  # chapter_id -> {compatible_path_ids, realm_id}
var _realm_rank: Dictionary = {}  # realm_id -> rank


func _init(catalog: ConfigCatalog = null) -> void:
	if catalog == null:
		return
	for row: Dictionary in catalog.get_csv_rows(&"realms"):
		_realm_rank[StringName(row["realm_id"])] = int(row["rank"])
	var technique_by_id: Dictionary = {}
	for row: Dictionary in catalog.get_csv_rows(&"technique_definitions"):
		technique_by_id[StringName(row["technique_id"])] = {
			"compatible_path_ids": _split_names(String(row.get("compatible_path_ids", ""))),
			"realm_id": StringName(row.get("realm_id", "")),
		}
	for row: Dictionary in catalog.get_csv_rows(&"technique_chapters"):
		var technique: Dictionary = technique_by_id.get(StringName(row["technique_id"]), {})
		if not technique.is_empty():
			_chapter_technique[StringName(row["chapter_id"])] = technique


func _split_names(value: String) -> Array[StringName]:
	var result: Array[StringName] = []
	for part: String in value.split("|", false):
		result.append(StringName(part))
	return result


func filter(world_state: WorldState, character: Variant, candidates: Array[Dictionary]) -> Dictionary:
	var legal: Array[Dictionary] = []
	var rejected: Array[Dictionary] = []
	for candidate: Dictionary in candidates:
		var reason: StringName = &""
		var effective: Dictionary = character.decision_state.personality.get_effective_values()
		var risk: int = int(effective.get("risk_taking", 50))
		var candidate_risk_weight := int(candidate.get("risk_weight", 0))
		# 人格门槛：极端冒险策略不适合谨慎者，极端稳妥策略不适合冒险者
		if candidate_risk_weight >= 3 and risk < 40:
			reason = &"personality_too_cautious"
		elif candidate_risk_weight <= -3 and risk > 60:
			reason = &"personality_too_bold"
		if reason.is_empty() and not SUPPORTED_PLAN_STEP_KINDS.has(StringName(candidate["plan_step_kind"])):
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
		elif StringName(candidate["plan_step_kind"]) == &"realm_breakthrough":
			if character.cultivation_state.substage_index != 3:
				reason = &"substage_not_late"
			elif character.cultivation_state.progress_to_next_realm < 8000:
				reason = &"realm_progress_insufficient"
			elif character.cultivation_state.mastered_chapter_ids.is_empty():
				reason = &"technique_not_mastered"
			elif not _owns_item(world_state, character, &"item_realm_core"):
				reason = &"breakthrough_material_missing"
			elif character.vital_state.health < 80:
				reason = &"health_insufficient"
		elif StringName(candidate["plan_step_kind"]) == &"study_technique":
			if character.cultivation_state.progress_to_next_realm < 4000:
				reason = &"cultivation_progress_insufficient"
			elif not _has_studyable_technique(world_state, character):
				reason = &"no_studyable_technique_available"
		elif StringName(candidate["plan_step_kind"]) == &"move_base":
			if _at_org_base(world_state, character):
				reason = &"already_at_org_base"
			elif character.cultivation_state.progress_to_next_realm < 8000:
				reason = &"realm_progress_insufficient"
		elif StringName(candidate["plan_step_kind"]) == &"move_hunt":
			if not _has_hunt_target(world_state, character):
				reason = &"no_plunder_target_available"
		if reason.is_empty():
			legal.append(candidate.duplicate(true))
		else:
			rejected.append({
				"reason_code": String(reason),
				"strategy_id": String(candidate["strategy_id"]),
			})
	return {"legal": legal, "rejected": rejected}


func _has_studyable_technique(world_state: WorldState, character: Variant) -> bool:
	# 人物持有本道途兼容、境界可达且未掌握的功法书章节
	if _chapter_technique.is_empty():
		return false
	for item: Variant in world_state.items.get_items_owned_by(character.runtime_id):
		if item.content_chapter_ids.is_empty():
			continue
		for chapter_id: StringName in item.content_chapter_ids:
			if character.cultivation_state.mastered_chapter_ids.has(chapter_id):
				continue
			var technique: Dictionary = _chapter_technique.get(chapter_id, {})
			if technique.is_empty():
				continue
			if not (technique.get("compatible_path_ids") as Array[StringName]).has(character.path_definition_id):
				continue
			# 境界检查：功法要求境界不得高于人物当前境界
			var required_rank := int(_realm_rank.get(StringName(technique.get("realm_id", "")), 0))
			var character_rank := int(_realm_rank.get(character.realm_definition_id, 0))
			if required_rank > 0 and character_rank > 0 and required_rank > character_rank:
				continue
			return true
	return false


func _has_hunt_target(world_state: WorldState, character: Variant) -> bool:
	# 存在活跃追猎议题且目标地点与当前位置不同（路线未知也可探索式接近）
	for issue: Variant in character.decision_state.issues:
		if issue.issue_type_id != &"issue_plunder_pursuit" or not issue.is_active():
			continue
		var target_location_id := int(issue.evidence.get("holder_location_runtime_id", 0))
		if target_location_id > 0 and target_location_id != character.location_runtime_id:
			return true
	return false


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
