class_name StrategyLegalityFilter
extends RefCounted

const SUPPORTED_PLAN_STEP_KINDS: Array[StringName] = [
	&"cultivate", &"recover", &"mentor", &"organization_support", &"move_explore", &"move_resource",
	&"gather_resource", &"maintain", &"study",
	&"attempt_challenge", &"substage_breakthrough", &"realm_breakthrough", &"study_technique", &"move_base",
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
		elif StringName(candidate["plan_step_kind"]) == &"study_technique":
			if not _has_studyable_technique(world_state, character):
				reason = &"no_studyable_technique_available"
		elif StringName(candidate["plan_step_kind"]) == &"move_base":
			if _at_org_base(world_state, character):
				reason = &"already_at_org_base"
			elif character.cultivation_state.progress_to_next_realm < 8000:
				reason = &"realm_progress_insufficient"
		if reason.is_empty():
			legal.append(candidate.duplicate(true))
		else:
			rejected.append({
				"reason_code": String(reason),
				"strategy_id": String(candidate["strategy_id"]),
			})
	return {"legal": legal, "rejected": rejected}


func _has_studyable_technique(world_state: WorldState, character: Variant) -> bool:
	# 人物在基地，且基地存有本道途兼容、境界可达且未掌握的功法书章节
	if not _at_org_base(world_state, character):
		return false
	if _chapter_technique.is_empty():
		return false
	var base_location_id: int = world_state.organizations.get_organization(character.organization_runtime_id).base_location_runtime_id
	for item: Variant in world_state.items.get_items_at_location(base_location_id):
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
