class_name OrganizationAffairService
extends RefCounted

const DOMAIN_FILE_ID: StringName = &"organization_affair_domains"
const ISSUE_SCRIPT := preload("res://src/sim/state/organizations/organization_issue_state.gd")
const AUTHORITY_SCRIPT := preload("res://src/sim/organizations/organization_authority_service.gd")
const EXPECTED_DOMAIN_IDS: Array[StringName] = [
	&"survival_defense",
	&"resource_logistics",
	&"member_development",
	&"territory_external_action",
	&"internal_governance",
	&"intelligence_relations_opportunity",
]

# 1.8 招募：宗门活跃成员低于此阈值且有在世散修可招时，生成招募议题（参照 transport issue 范式）。
const RECRUIT_TRIGGER_ACTIVE_MEMBER_THRESHOLD: int = 5
# 招募被拒后的目标冷却：冷却期内不再选同一散修（可随时间推移再次接触——其境遇可能变化）。
const RECRUIT_REFUSAL_COOLDOWN_TICKS: int = 6 * 30 * 1440  # 6 个标准月

var _domains: Dictionary = {}
var _ordered_domain_ids: Array[StringName] = []
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	if catalog == null:
		_errors.append("宗门事务服务缺少配置目录。")
		return
	for row: Dictionary in catalog.get_csv_rows(DOMAIN_FILE_ID):
		_register_domain(row)
	for domain_id: StringName in EXPECTED_DOMAIN_IDS:
		if not _domains.has(domain_id):
			_errors.append("宗门事务缺少领域：%s。" % domain_id)
	_ordered_domain_ids.sort_custom(func(left: StringName, right: StringName) -> bool:
		var left_order := int((_domains.get(left, {}) as Dictionary).get("sort_order", 0))
		var right_order := int((_domains.get(right, {}) as Dictionary).get("sort_order", 0))
		return left_order < right_order if left_order != right_order else String(left) < String(right)
	)


func get_errors() -> Array[String]:
	return _errors.duplicate()


func get_domain(domain_id: StringName) -> Dictionary:
	return Dictionary(_domains.get(domain_id, {})).duplicate(true)


func get_ordered_domain_ids() -> Array[StringName]:
	return _ordered_domain_ids.duplicate()


func review_and_upsert(world_state: WorldState, organization: Variant, readable_reports: Array[RefCounted]) -> Dictionary:
	var errors: Array[String] = []
	var created_issue_ids: Array[int] = []
	var domain_reviews: Array[Dictionary] = []
	var reports := readable_reports.duplicate()
	reports.sort_custom(func(left: RefCounted, right: RefCounted) -> bool: return left.runtime_id < right.runtime_id)
	for domain_id: StringName in _ordered_domain_ids:
		var definition: Dictionary = _domains[domain_id]
		var review := {
			"candidate_count": 0,
			"display_name": String(definition["display_name"]),
			"domain_id": String(domain_id),
			"rejection_reasons": [] as Array[String],
			"source_report_runtime_ids": [] as Array[int],
		}
		if domain_id == &"resource_logistics":
			_review_resource_logistics(world_state, organization, reports, review, created_issue_ids, errors)
		elif domain_id == &"member_development":
			_review_member_development(world_state, organization, review)
			_review_recruit_need(world_state, organization, created_issue_ids, errors)
		elif domain_id == &"territory_external_action":
			_review_territory_external_action(world_state, organization, review)
		else:
			(review["rejection_reasons"] as Array[String]).append("no_supported_trigger")
		domain_reviews.append(review)
	var prioritized_issues := get_active_issues_in_priority_order(organization)
	organization.last_affair_review = {
		"domain_reviews": domain_reviews,
		"manager_character_runtime_id": organization.manager_character_runtime_id,
		"reviewed_sim_tick": world_state.absolute_sim_tick,
		"selected_issue_runtime_id": 0 if prioritized_issues.is_empty() else prioritized_issues[0].runtime_id,
	}
	return {"created_issue_ids": created_issue_ids, "errors": errors}


func _review_member_development(world_state: WorldState, organization: Variant, review: Dictionary) -> void:
	var available_manual_count := 0
	for item: Variant in world_state.items.get_items_at_location(organization.base_location_runtime_id):
		if item.content_chapter_ids.is_empty() or item.reserved_job_runtime_id > 0 or item.reserved_trade_runtime_id > 0:
			continue
		if item.claimant_kind in [&"organization", &"unowned"] and (item.claimant_kind == &"unowned" or item.claimant_runtime_id == organization.runtime_id):
			available_manual_count += 1
	var available_member_count := 0
	for character_runtime_id: int in world_state.characters.get_runtime_ids_in_organization(organization.runtime_id):
		var character: Variant = world_state.characters.get_character(character_runtime_id)
		if character.life_state == &"alive" and character.location_runtime_id == organization.base_location_runtime_id and character.decision_state.foreground_job_runtime_id <= 0:
			available_member_count += 1
	review["candidate_count"] = mini(available_manual_count, available_member_count)
	if available_manual_count <= 0:
		_append_unique_reason(review, "no_available_technique_manual_at_base")
	if available_member_count <= 0:
		_append_unique_reason(review, "no_available_member_at_base")
	if int(review["candidate_count"]) > 0:
		_append_unique_reason(review, "training_candidate_available")


func _review_territory_external_action(world_state: WorldState, organization: Variant, review: Dictionary) -> void:
	var active_count := 0
	for issue: RefCounted in organization.issues:
		if issue.domain_id == &"territory_external_action" and issue.is_active():
			active_count += 1
	review["candidate_count"] = active_count
	if active_count > 0:
		return
	if organization.territory_cell_runtime_ids.size() >= 10:
		_append_unique_reason(review, "organization_territory_limit_reached")
		return
	var occupied := 0
	for cell_data: Dictionary in world_state.map_state.to_canonical_dict()["cells"]:
		if int(cell_data["owner_organization_runtime_id"]) > 0:
			occupied += 1
	if (occupied + 1) * 100 > world_state.map_state.get_cell_count() * 40:
		_append_unique_reason(review, "world_territory_occupancy_limit_reached")
	else:
		_append_unique_reason(review, "awaiting_adjacent_cell_and_formation_core_check")


func get_active_issues_in_priority_order(organization: Variant) -> Array[RefCounted]:
	var result: Array[RefCounted] = []
	if organization == null:
		return result
	for issue: RefCounted in organization.issues:
		if issue.is_active():
			result.append(issue)
	result.sort_custom(func(left: RefCounted, right: RefCounted) -> bool:
		var rank := {&"free": 100, &"planned": 200, &"critical_timed": 300, &"emergency": 400}
		var left_rank := int(rank.get(left.priority_tier, 0))
		var right_rank := int(rank.get(right.priority_tier, 0))
		if left_rank != right_rank:
			return left_rank > right_rank
		var left_deadline: int = 9223372036854775807 if left.deadline_sim_tick < 0 else left.deadline_sim_tick
		var right_deadline: int = 9223372036854775807 if right.deadline_sim_tick < 0 else right.deadline_sim_tick
		if left_deadline != right_deadline:
			return left_deadline < right_deadline
		if left.first_seen_sim_tick != right.first_seen_sim_tick:
			return left.first_seen_sim_tick < right.first_seen_sim_tick
		return left.runtime_id < right.runtime_id
	)
	return result


func _review_resource_logistics(world_state: WorldState, organization: Variant, reports: Array[RefCounted], review: Dictionary, created_issue_ids: Array[int], errors: Array[String]) -> void:
	var matched_report := false
	for report: RefCounted in reports:
		if report.domain_id != &"resource_logistics":
			continue
		matched_report = true
		(review["source_report_runtime_ids"] as Array[int]).append(report.runtime_id)
		if report.fact_summary_code != &"important_item_at_outpost":
			_append_unique_reason(review, "unsupported_fact_summary")
			continue
		if report.subject_kind != &"item":
			_append_unique_reason(review, "subject_must_be_item")
			continue
		var item: Variant = world_state.items.get_item(report.subject_runtime_id)
		if item == null:
			_append_unique_reason(review, "subject_item_missing")
			continue
		if item.location_runtime_id <= 0:
			_append_unique_reason(review, "item_not_at_location")
			continue
		if item.location_runtime_id == organization.base_location_runtime_id:
			_append_unique_reason(review, "item_already_at_main_base")
			continue
		var upsert_result := _upsert_transport_issue(world_state, organization, report, item)
		errors.append_array(upsert_result.get("errors", []))
		if bool(upsert_result.get("created", false)):
			created_issue_ids.append(int(upsert_result["issue_runtime_id"]))
		review["candidate_count"] = int(review["candidate_count"]) + 1
	if not matched_report:
		_append_unique_reason(review, "no_readable_resource_logistics_report")


func _upsert_transport_issue(world_state: WorldState, organization: Variant, report: RefCounted, item: Variant) -> Dictionary:
	var merge_key := "transport_important_item|item:%d|destination:%d" % [item.runtime_id, organization.base_location_runtime_id]
	for issue: RefCounted in organization.issues:
		if issue.merge_key != merge_key or not issue.is_active():
			continue
		if not issue.source_report_runtime_ids.has(report.runtime_id):
			issue.source_report_runtime_ids.append(report.runtime_id)
			issue.source_report_runtime_ids.sort()
			issue.occurrence_count += 1
			issue.revision += 1
			issue.last_seen_sim_tick = world_state.absolute_sim_tick
		return {"created": false, "errors": [] as Array[String], "issue_runtime_id": issue.runtime_id}
	var issue := ISSUE_SCRIPT.new()
	issue.runtime_id = world_state.allocate_runtime_id()
	issue.organization_runtime_id = organization.runtime_id
	issue.merge_key = merge_key
	issue.issue_type_id = &"transport_important_item"
	issue.domain_id = &"resource_logistics"
	issue.subject_kind = &"item"
	issue.subject_runtime_id = item.runtime_id
	issue.priority_tier = &"planned"
	issue.first_seen_sim_tick = world_state.absolute_sim_tick
	issue.last_seen_sim_tick = world_state.absolute_sim_tick
	issue.deadline_sim_tick = report.expires_sim_tick if report.expires_sim_tick > 0 else -1
	issue.source_report_runtime_ids = [report.runtime_id]
	issue.eligible_candidates = [{
		"candidate_id": "propose_transport_to_main_base",
		"destination_location_runtime_id": organization.base_location_runtime_id,
		"source_location_runtime_id": item.location_runtime_id,
	}]
	issue.rejected_candidates = [{
		"candidate_id": "transport_without_decision",
		"reason_code": "decision_required_before_execution",
	}]
	issue.evidence = {
		"destination_location_runtime_id": organization.base_location_runtime_id,
		"item_runtime_id": item.runtime_id,
		"source_location_runtime_id": item.location_runtime_id,
	}
	issue.manager_explanation = {
		"reason_code": "important_item_outside_main_base",
		"source_report_runtime_id": report.runtime_id,
	}
	issue.last_reason_code = &"important_item_outside_main_base"
	var validation_errors: Array[String] = issue.validate("宗门%d" % organization.runtime_id)
	if not validation_errors.is_empty():
		return {"created": false, "errors": validation_errors, "issue_runtime_id": 0}
	if not world_state.organizations.add_issue(organization.runtime_id, issue):
		return {"created": false, "errors": ["宗门%d议题加入权威集合失败。" % organization.runtime_id], "issue_runtime_id": 0}
	return {"created": true, "errors": [] as Array[String], "issue_runtime_id": issue.runtime_id}


func _review_recruit_need(world_state: WorldState, organization: Variant, created_issue_ids: Array[int], errors: Array[String]) -> void:
	if organization.is_dissolved():
		return
	var active_member_count := 0
	for cid: int in world_state.characters.get_runtime_ids_in_organization(organization.runtime_id):
		var c: Variant = world_state.characters.get_character(cid)
		if c != null and c.life_state == &"alive":
			active_member_count += 1
	if active_member_count >= RECRUIT_TRIGGER_ACTIVE_MEMBER_THRESHOLD:
		return
	# 已有活跃招募议题则不重复生成；但若其命名目标已失效（死亡/入宗）或在拒绝冷却期内，
	# 刷新为当前最小在世散修（排除冷却中的拒绝者），避免议题永久不可发布或反复纠缠同一散修。
	for issue: RefCounted in organization.issues:
		if issue.issue_type_id == &"recruit_disciple" and issue.is_active():
			var refused: Dictionary = _active_refused_candidates(world_state, issue)
			var subject: Variant = world_state.characters.get_character(int(issue.subject_runtime_id))
			if subject != null and subject.life_state == &"alive" \
					and int(subject.organization_runtime_id) == 0 \
					and not refused.has(subject.runtime_id):
				return
			var fresh_candidate: int = _pick_recruit_candidate(world_state, refused)
			if fresh_candidate <= 0:
				return
			issue.subject_runtime_id = fresh_candidate
			issue.last_seen_sim_tick = world_state.absolute_sim_tick
			issue.last_reason_code = &"recruit_target_refreshed"
			issue.revision += 1
			# 合并而非覆盖：保留拒绝冷却名单（refused_candidate_runtime_ids），只更新目标。
			var evidence: Dictionary = issue.evidence.duplicate(true)
			evidence["candidate_runtime_id"] = fresh_candidate
			issue.evidence = evidence
			return
	var candidate_id: int = _pick_recruit_candidate(world_state)
	if candidate_id <= 0:
		return
	var upsert_result := _upsert_recruit_issue(world_state, organization, candidate_id)
	errors.append_array(upsert_result.get("errors", []))
	if bool(upsert_result.get("created", false)):
		created_issue_ids.append(int(upsert_result["issue_runtime_id"]))


# 拒绝冷却：议题证据中记录过、且仍在冷却期内的拒绝目标集合（runtime_id -> true）。
func _active_refused_candidates(world_state: WorldState, issue: Variant) -> Dictionary:
	var result: Dictionary = {}
	for entry: Dictionary in issue.evidence.get("refused_candidate_runtime_ids", []):
		var tick: int = int(entry.get("refused_sim_tick", 0))
		if tick + RECRUIT_REFUSAL_COOLDOWN_TICKS > world_state.absolute_sim_tick:
			result[int(entry.get("runtime_id", 0))] = true
	return result


func _pick_recruit_candidate(world_state: WorldState, excluded: Dictionary = {}) -> int:
	# 在已知在世散修（organization_runtime_id==0）中确定性地选最小运行ID者作为招募目标候选；
	# excluded 为拒绝冷却中的散修集合（不入候选）。
	var best := 0
	for cid: int in world_state.characters.get_runtime_ids():
		if cid <= 0 or excluded.has(cid):
			continue
		if best != 0 and cid >= best:
			continue
		var c: Variant = world_state.characters.get_character(cid)
		if c == null or c.life_state != &"alive" or int(c.organization_runtime_id) != 0:
			continue
		best = cid
	return best


func _upsert_recruit_issue(world_state: WorldState, organization: Variant, candidate_runtime_id: int) -> Dictionary:
	var merge_key := "recruit_disciple|org:%d" % organization.runtime_id
	for issue: RefCounted in organization.issues:
		if issue.merge_key != merge_key or not issue.is_active():
			continue
		return {"created": false, "errors": [] as Array[String], "issue_runtime_id": issue.runtime_id}
	var issue := ISSUE_SCRIPT.new()
	issue.runtime_id = world_state.allocate_runtime_id()
	issue.organization_runtime_id = organization.runtime_id
	issue.merge_key = merge_key
	issue.issue_type_id = &"recruit_disciple"
	issue.domain_id = &"member_development"
	issue.subject_kind = &"character"
	issue.subject_runtime_id = candidate_runtime_id
	issue.priority_tier = &"planned"
	issue.first_seen_sim_tick = world_state.absolute_sim_tick
	issue.last_seen_sim_tick = world_state.absolute_sim_tick
	issue.deadline_sim_tick = -1
	issue.eligible_candidates = [{
		"candidate_id": "propose_recruit_disciple",
	}]
	issue.rejected_candidates = [{
		"candidate_id": "recruit_without_decision",
		"reason_code": "decision_required_before_execution",
	}]
	issue.evidence = {
		"organization_runtime_id": organization.runtime_id,
		"candidate_runtime_id": candidate_runtime_id,
	}
	issue.manager_explanation = {
		"reason_code": "active_members_below_threshold",
		"threshold": RECRUIT_TRIGGER_ACTIVE_MEMBER_THRESHOLD,
	}
	issue.last_reason_code = &"active_members_below_threshold"
	var validation_errors: Array[String] = issue.validate("宗门%d" % organization.runtime_id)
	if not validation_errors.is_empty():
		return {"created": false, "errors": validation_errors, "issue_runtime_id": 0}
	if not world_state.organizations.add_issue(organization.runtime_id, issue):
		return {"created": false, "errors": ["宗门%d议题加入权威集合失败。" % organization.runtime_id], "issue_runtime_id": 0}
	return {"created": true, "errors": [] as Array[String], "issue_runtime_id": issue.runtime_id}


func _append_unique_reason(review: Dictionary, reason: String) -> void:
	var reasons: Array[String] = review["rejection_reasons"]
	if not reasons.has(reason):
		reasons.append(reason)


func _register_domain(row: Dictionary) -> void:
	var domain_id := StringName(String(row.get("domain_id", "")))
	if domain_id.is_empty() or _domains.has(domain_id) or not EXPECTED_DOMAIN_IDS.has(domain_id):
		_errors.append("宗门事务领域ID为空、重复或未知：%s。" % domain_id)
		return
	var required_permission_id := StringName(String(row.get("required_permission_id", "")))
	if not AUTHORITY_SCRIPT.ALLOWED_PERMISSION_IDS.has(required_permission_id):
		_errors.append("宗门事务领域%s引用未知权限%s。" % [domain_id, required_permission_id])
	_domains[domain_id] = {
		"display_name": String(row.get("display_name", "")),
		"domain_id": domain_id,
		"required_permission_id": required_permission_id,
		"sort_order": int(row.get("sort_order", 0)),
	}
	_ordered_domain_ids.append(domain_id)
