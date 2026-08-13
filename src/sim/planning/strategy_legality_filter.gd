class_name StrategyLegalityFilter
extends RefCounted

const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")
const MATERIAL_REALM_MAP := preload("res://src/sim/config/material_realm_map.gd")

const SUPPORTED_PLAN_STEP_KINDS: Array[StringName] = [
	&"cultivate", &"recover", &"mentor", &"socialize", &"inquire", &"organization_support", &"move_explore", &"move_resource",
	&"gather_resource", &"maintain", &"study",
	&"attempt_challenge", &"substage_breakthrough", &"realm_breakthrough", &"study_technique", &"move_base",
	&"move_hunt", &"use_lifespan_pill", &"write_technique",
	&"travel_apply_join", &"travel_recruit", &"travel_attack_array",
]

var _chapter_technique: Dictionary = {}  # chapter_id -> {compatible_path_ids, realm_id}
var _realm_rank: Dictionary = {}  # realm_id -> rank
var _stage_books: RefCounted


func _init(catalog: ConfigCatalog = null) -> void:
	if catalog == null:
		return
	_stage_books = STAGE_BOOK_SCRIPT.new(catalog)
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
		# 成长阶梯上下文：本过滤器是流水线中唯一同时持有 world_state 与 _stage_books 的环节，
		# 故由它标注"此人卡在成长阶梯第一级"这一事实，供 scorer 施加阶梯加成。
		var growth_ladder_blocked := false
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
			elif not _owns_item(world_state, character, MATERIAL_REALM_MAP.pill_for_realm(character.realm_definition_id)):
				reason = &"breakthrough_material_missing"
			elif character.vital_state.health < 60:
				reason = &"health_insufficient"
		elif StringName(candidate["plan_step_kind"]) == &"realm_breakthrough":
			if character.cultivation_state.substage_index != 3:
				reason = &"substage_not_late"
			elif character.cultivation_state.progress_to_next_realm < 8000:
				reason = &"realm_progress_insufficient"
			elif int(_stage_books.progress(character)["mastered_count"]) < STAGE_BOOK_SCRIPT.QUALIFICATION_COUNT:
				reason = &"current_stage_techniques_insufficient"
			elif not _owns_item(world_state, character, MATERIAL_REALM_MAP.core_for_next_realm(MATERIAL_REALM_MAP.next_realm_of(character.realm_definition_id))):
				reason = &"breakthrough_material_missing"
			elif character.vital_state.health < 80:
				reason = &"health_insufficient"
		elif StringName(candidate["plan_step_kind"]) == &"use_lifespan_pill":
			# 仅当确实持有寿元丹才合法；CD/加寿上限由评分 gap 自然抑制（不持有则永不入选）。
			# 服用动作本身零前置资源，故合法性闸门只问"有没有丹"。
			if not _owns_lifespan_pill(world_state, character):
				reason = &"lifespan_pill_not_owned"
		elif StringName(candidate["plan_step_kind"]) == &"study_technique":
			if not _has_active_study_job(character) and not _has_studyable_technique(world_state, character):
				reason = &"no_studyable_technique_available"
			else:
				growth_ladder_blocked = _is_growth_ladder_blocked(world_state, character)
		elif StringName(candidate["plan_step_kind"]) == &"write_technique":
			# 抄录（传布）：须已掌握≥1 当前阶段章，才有可传抄的内容；未掌握则无书可抄。
			if int(_stage_books.progress(character)["mastered_count"]) < 1:
				reason = &"no_mastered_current_stage_technique"
		elif StringName(candidate["plan_step_kind"]) == &"move_base":
			if _at_org_base(world_state, character):
				reason = &"already_at_org_base"
			elif not _stage_books.can_return_to_base_for_missing_book(world_state, character):
				reason = &"current_stage_book_not_reachable_at_base"
		elif StringName(candidate["plan_step_kind"]) == &"move_hunt":
			if not _has_hunt_target(world_state, character):
				reason = &"no_plunder_target_available"
		elif StringName(candidate["plan_step_kind"]) == &"gather_resource":
			# 采集资源必须身处资源点；成为常备候选后需以此闸门防止“凭空采集”。
			if not _at_resource_site(world_state, character):
				reason = &"not_at_resource_site"
		elif StringName(candidate["plan_step_kind"]) == &"move_resource":
			# 前往已知资源点：必须身不在资源点且确实已知某个资源点。
			if _at_resource_site(world_state, character) or not _knows_resource_site(world_state, character):
				reason = &"no_known_resource_site_to_visit"
		if reason.is_empty():
			var legal_candidate: Dictionary = candidate.duplicate(true)
			if growth_ladder_blocked:
				legal_candidate["growth_ladder_blocked"] = true
			legal.append(legal_candidate)
		else:
			rejected.append({
				"reason_code": String(reason),
				"strategy_id": String(candidate["strategy_id"]),
			})
	return {"legal": legal, "rejected": rejected}


## 成长阶梯是否卡在第一级：当前阶段书池掌握数未达标，且手边确有一本能推进该阶梯的书。
## 必须同时要求“当前阶段书可访问”——合法性闸 `_has_studyable_technique` 用的是
## “任意兼容章节”的宽口径，与突破闸统计的“当前阶段书池掌握数”并非同一口径。
## 若只凭掌握数就加成，人物会陷入“反复研读与阶梯无关的书”的死循环（掌握数永不增长）。
func _is_growth_ladder_blocked(world_state: WorldState, character: Variant) -> bool:
	if _stage_books == null:
		return false
	if int(_stage_books.progress(character)["mastered_count"]) >= STAGE_BOOK_SCRIPT.QUALIFICATION_COUNT:
		return false
	return not _stage_books.select_accessible_missing_current_stage_book(world_state, character).is_empty()


func _has_active_study_job(character: Variant) -> bool:
	for job: Variant in character.decision_state.jobs:
		if job.job_type == &"study_technique" and job.status in [&"scheduled", &"running"]:
			return true
	return false


func _has_studyable_technique(world_state: WorldState, character: Variant) -> bool:
	# 四把尺拍板①·破 P3 错书死循环：只认「当前阶段书」(select_accessible_missing_current_stage_book)，
	# 不再接受任意兼容章节。这样研习只会实装当前阶段书，掌握数(阶段池)与突破门槛口径对齐，
	# 角色不会陷入"反复研读与阶梯无关的书、掌握数永不增长"的死循环。
	if _stage_books != null:
		return not _stage_books.select_accessible_missing_current_stage_book(world_state, character).is_empty()
	if _chapter_technique.is_empty():
		return false
	for raw_item: Dictionary in world_state.items.to_canonical_array():
		var item: Variant = world_state.items.get_item(int(raw_item["runtime_id"]))
		if not _item_accessible(world_state, character, item):
			continue
		if item.reserved_trade_runtime_id > 0 or item.reserved_job_runtime_id > 0:
			continue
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
			var required_rank := int(_realm_rank.get(StringName(technique.get("realm_id", "")), 99))
			var character_rank := int(_realm_rank.get(character.realm_definition_id, 0))
			if required_rank > character_rank:
				continue
			return true
	return false


func _item_accessible(world_state: WorldState, character: Variant, item: Variant) -> bool:
	if item.owner_character_runtime_id == character.runtime_id or item.location_runtime_id == character.location_runtime_id:
		return true
	if item.container_item_runtime_id > 0:
		var container: Variant = world_state.items.get_item(item.container_item_runtime_id)
		return container != null and (
			container.owner_character_runtime_id == character.runtime_id
			or container.location_runtime_id == character.location_runtime_id
		)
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


func _at_resource_site(world_state: WorldState, character: Variant) -> bool:
	var location: Variant = world_state.map_state.get_location(character.location_runtime_id)
	return location != null and location.location_type == &"resource_site"


func _knows_resource_site(world_state: WorldState, character: Variant) -> bool:
	for location_runtime_id: int in character.decision_state.cognition.known_location_runtime_ids:
		var location: Variant = world_state.map_state.get_location(location_runtime_id)
		if location != null and location.location_type == &"resource_site":
			return true
	return false


func _owns_item(world_state: WorldState, character: Variant, definition_id: StringName) -> bool:
	if world_state == null or world_state.items == null:
		return false
	for item: Variant in world_state.items.get_items_owned_by(character.runtime_id):
		if item.definition_id == definition_id:
			return true
	return false


func _owns_lifespan_pill(world_state: WorldState, character: Variant) -> bool:
	if world_state == null or world_state.items == null:
		return false
	for item: Variant in world_state.items.get_items_owned_by(character.runtime_id):
		if String(item.definition_id).begins_with("item_lifespan_pill_"):
			return true
	return false


func _at_org_base(world_state: WorldState, character: Variant) -> bool:
	if character.organization_runtime_id <= 0:
		return false
	var organization: Variant = world_state.organizations.get_organization(character.organization_runtime_id)
	return organization != null and character.location_runtime_id == organization.base_location_runtime_id


func _substage_required(substage_index: int) -> int:
	return 1500 if substage_index == 1 else 3000
