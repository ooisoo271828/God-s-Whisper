class_name QueryService
extends RefCounted

const FLOW_SNAPSHOT_SCRIPT := preload("res://src/sim/queries/snapshots/simulation_flow_snapshot.gd")
const MAP_OVERVIEW_SCRIPT := preload("res://src/sim/queries/snapshots/map_overview_snapshot.gd")
const MAP_CELL_SUMMARY_SCRIPT := preload("res://src/sim/queries/snapshots/map_cell_summary_snapshot.gd")
const MAP_CELL_DETAIL_SCRIPT := preload("res://src/sim/queries/snapshots/map_cell_detail_snapshot.gd")
const LOCATION_DETAIL_SCRIPT := preload("res://src/sim/queries/snapshots/location_detail_snapshot.gd")
const CHARACTER_SUMMARY_SCRIPT := preload("res://src/sim/queries/snapshots/character_summary_snapshot.gd")
const CHARACTER_DETAIL_SCRIPT := preload("res://src/sim/queries/snapshots/character_detail_snapshot.gd")
const ORGANIZATION_SUMMARY_SCRIPT := preload("res://src/sim/queries/snapshots/organization_summary_snapshot.gd")
const ORGANIZATION_DETAIL_SCRIPT := preload("res://src/sim/queries/snapshots/organization_detail_snapshot.gd")
const MONTH_SUMMARY_SCRIPT := preload("res://src/sim/queries/snapshots/month_summary_snapshot.gd")
const WORLD_EVENT_FEED_SCRIPT := preload("res://src/sim/queries/snapshots/world_event_feed_snapshot.gd")
const CHARACTER_ACTIVITY_HISTORY_SCRIPT := preload("res://src/sim/queries/snapshots/character_activity_history_snapshot.gd")
const ORGANIZATION_AUTHORITY_SCRIPT := preload("res://src/sim/organizations/organization_authority_service.gd")
const WORLD_HISTORY_SCRIPT := preload("res://src/sim/history/world_history_service.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")

var _world_state: WorldState
var _calendar_service: CalendarService
var _config_catalog: ConfigCatalog
var _state_hash_service := StateHashService.new()
var _organization_authority: RefCounted
var _stage_books: RefCounted


func _init(world_state: WorldState, calendar_service: CalendarService, config_catalog: ConfigCatalog) -> void:
	_world_state = world_state
	_calendar_service = calendar_service
	_config_catalog = config_catalog
	_organization_authority = ORGANIZATION_AUTHORITY_SCRIPT.new(config_catalog)
	_stage_books = STAGE_BOOK_SCRIPT.new(config_catalog)


func get_world_overview() -> WorldOverviewSnapshot:
	var snapshot := WorldOverviewSnapshot.new()
	snapshot.status = &"READY" if _world_state.is_initialized else &"UNINITIALIZED"
	snapshot.absolute_sim_tick = _world_state.absolute_sim_tick
	snapshot.world_seed = _world_state.world_seed
	snapshot.project_version = String(ProjectSettings.get_setting("application/config/version", "-"))
	snapshot.rules_version = ConfigService.CURRENT_RULES_VERSION
	if _config_catalog != null:
		snapshot.data_version = _config_catalog.data_version
		snapshot.data_manifest_hash = _config_catalog.manifest_hash
		snapshot.calendar_profile_id = _config_catalog.calendar_profile_id
		snapshot.calendar_profile_version = _config_catalog.calendar_profile_version
	if _world_state.is_initialized:
		snapshot.next_runtime_id = _world_state.runtime_id_allocator.next_runtime_id
		snapshot.random_algorithm_version = _world_state.random_streams.ALGORITHM_VERSION
		snapshot.random_stream_count = _world_state.random_streams.get_stream_count()
		snapshot.event_count = _world_state.event_store.get_event_count()
		snapshot.state_hash_schema_version = StateHashService.STATE_HASH_SCHEMA_VERSION
		snapshot.state_hash = _state_hash_service.calculate(_world_state, _config_catalog)
		snapshot.calendar_date = _calendar_service.date_from_sim_tick(_world_state.absolute_sim_tick)
		if snapshot.calendar_date != null:
			snapshot.calendar_display = snapshot.calendar_date.format_display()
		for event: DomainEvent in _world_state.event_store.get_recent_events(8):
			snapshot.last_event_id = event.event_id
			snapshot.log_lines.append(_format_event(event))
	else:
		snapshot.log_lines.append("模拟会话尚未初始化。")
	return snapshot


func get_simulation_flow_snapshot(control_state: Dictionary = {}) -> RefCounted:
	var snapshot := FLOW_SNAPSHOT_SCRIPT.new()
	var flow: Variant = _world_state.flow_state
	snapshot.month_index = flow.month_index
	snapshot.month_start_sim_tick = flow.month_start_sim_tick
	snapshot.next_month_sim_tick = flow.next_month_sim_tick
	snapshot.phase_index = flow.phase_index
	snapshot.phase_id = flow.phase_id
	snapshot.status = flow.status
	snapshot.state_version = flow.state_version
	snapshot.last_error_code = flow.last_error_code
	snapshot.is_running_continuously = bool(control_state.get("is_running_continuously", false))
	snapshot.display_speed = StringName(control_state.get("display_speed", "normal"))
	snapshot.next_key_moment = control_state.get("next_key_moment", {}).duplicate(true)
	return snapshot


func get_map_overview() -> RefCounted:
	var snapshot := MAP_OVERVIEW_SCRIPT.new()
	var map_data: Dictionary = _world_state.map_state.to_canonical_dict()
	var organizations: Array[Dictionary] = _world_state.organizations.to_canonical_array()
	var characters: Array[Dictionary] = _world_state.characters.to_canonical_array()
	var organization_by_id := _index_by_runtime_id(organizations)
	var character_count_by_cell: Dictionary = {}
	for character: Dictionary in characters:
		var cell_id := int(character["cell_runtime_id"])
		character_count_by_cell[cell_id] = int(character_count_by_cell.get(cell_id, 0)) + 1
	var base_cell_ids := _get_base_cell_ids(organizations, map_data["locations"])
	snapshot.width = int(map_data["width"])
	snapshot.height = int(map_data["height"])
	snapshot.location_count = map_data["locations"].size()
	snapshot.route_count = map_data["routes"].size()
	snapshot.character_count = characters.size()
	snapshot.abundance_counts = {"poor": 0, "normal": 0, "rich": 0}
	var cells: Array[Dictionary] = map_data["cells"]
	cells.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return int(left["y"]) < int(right["y"]) or (int(left["y"]) == int(right["y"]) and int(left["x"]) < int(right["x"]))
	)
	for cell: Dictionary in cells:
		var abundance := String(cell["abundance"])
		snapshot.abundance_counts[abundance] = int(snapshot.abundance_counts.get(abundance, 0)) + 1
		snapshot.cells.append(_make_cell_summary(cell, organization_by_id, character_count_by_cell, base_cell_ids))
	return snapshot


## 6B.7：空间总览——按 8×8 宏格聚合亚格坐标、地点与人物位置，支持亚格下钻。
func get_spatial_overview() -> Dictionary:
	var map_data: Dictionary = _world_state.map_state.to_canonical_dict()
	var characters: Array[Dictionary] = _world_state.characters.to_canonical_array()
	var macros: Array[Dictionary] = []
	for my: int in range(8):
		for mx: int in range(8):
			var macro_entry := {
				"macro_x": mx, "macro_y": my,
				"locations": [], "characters": [], "content_points": []
			}
			for loc: Dictionary in map_data["locations"]:
				var lx: int = int(loc.get("subgrid_x", 0))
				var ly: int = int(loc.get("subgrid_y", 0))
				if lx / 5 == mx and ly / 5 == my:
					macro_entry["locations"].append({
						"runtime_id": int(loc["runtime_id"]),
						"definition_id": String(loc["definition_id"]),
						"location_type": String(loc["location_type"]),
						"subgrid_x": lx, "subgrid_y": ly
					})
					if String(loc["location_type"]) in ["resource_site", "challenge_site"]:
						macro_entry["content_points"].append({
							"definition_id": String(loc["definition_id"]),
							"subgrid_x": lx, "subgrid_y": ly,
							"kind": String(loc["location_type"])
						})
			for ch: Dictionary in characters:
				var cx: int = int(ch.get("subgrid_x", 0))
				var cy: int = int(ch.get("subgrid_y", 0))
				if cx / 5 == mx and cy / 5 == my:
					macro_entry["characters"].append({
						"runtime_id": int(ch["runtime_id"]),
						"definition_id": String(ch["definition_id"]),
						"subgrid_x": cx, "subgrid_y": cy,
						"location_runtime_id": int(ch["location_runtime_id"])
					})
			macros.append(macro_entry)
	return {"macro_grid": 8, "subgrid_grid": 40, "macros": macros}


func get_map_cell_detail(cell_runtime_id: int) -> RefCounted:
	var map_data: Dictionary = _world_state.map_state.to_canonical_dict()
	var cell := _find_by_runtime_id(map_data["cells"], cell_runtime_id)
	if cell.is_empty():
		return null
	var organizations: Array[Dictionary] = _world_state.organizations.to_canonical_array()
	var characters: Array[Dictionary] = _world_state.characters.to_canonical_array()
	var organization_by_id := _index_by_runtime_id(organizations)
	var character_count_by_cell: Dictionary = {}
	for character: Dictionary in characters:
		var character_cell_id := int(character["cell_runtime_id"])
		character_count_by_cell[character_cell_id] = int(character_count_by_cell.get(character_cell_id, 0)) + 1
	var snapshot := MAP_CELL_DETAIL_SCRIPT.new()
	snapshot.summary = _make_cell_summary(cell, organization_by_id, character_count_by_cell, _get_base_cell_ids(organizations, map_data["locations"]))
	var location_ids: Dictionary = {}
	for location: Dictionary in map_data["locations"]:
		if int(location["cell_runtime_id"]) == cell_runtime_id:
			location_ids[int(location["runtime_id"])] = true
			snapshot.locations.append(_location_summary_dict(location))
	for route: Dictionary in map_data["routes"]:
		if location_ids.has(int(route["from_location_runtime_id"])) or location_ids.has(int(route["to_location_runtime_id"])):
			snapshot.routes.append(route.duplicate(true))
	for character: Dictionary in characters:
		if int(character["cell_runtime_id"]) == cell_runtime_id:
			snapshot.characters.append(_character_list_dict(character, organization_by_id, _index_by_runtime_id(map_data["locations"])))
	return snapshot


func get_location_detail(location_runtime_id: int) -> RefCounted:
	var map_data: Dictionary = _world_state.map_state.to_canonical_dict()
	var location := _find_by_runtime_id(map_data["locations"], location_runtime_id)
	if location.is_empty():
		return null
	var location_by_id := _index_by_runtime_id(map_data["locations"])
	var character_data: Array[Dictionary] = _world_state.characters.to_canonical_array()
	var organization_by_id := _index_by_runtime_id(_world_state.organizations.to_canonical_array())
	var cell := _find_by_runtime_id(map_data["cells"], int(location["cell_runtime_id"]))
	var snapshot := LOCATION_DETAIL_SCRIPT.new()
	snapshot.runtime_id = int(location["runtime_id"])
	snapshot.definition_id = StringName(location["definition_id"])
	snapshot.display_name = String(location["display_name"])
	snapshot.location_type = StringName(location["location_type"])
	snapshot.cell_runtime_id = int(location["cell_runtime_id"])
	snapshot.cell_display_name = String(cell.get("display_name", ""))
	snapshot.is_primary = bool(location["is_primary"])
	snapshot.subgrid_x = int(location.get("subgrid_x", 0))
	snapshot.subgrid_y = int(location.get("subgrid_y", 0))
	snapshot.macro_x = snapshot.subgrid_x / 5
	snapshot.macro_y = snapshot.subgrid_y / 5
	for raw_tag: Variant in location["content_tags"]:
		snapshot.content_tags.append(StringName(raw_tag))
	for route: Dictionary in map_data["routes"]:
		var from_id := int(route["from_location_runtime_id"])
		var to_id := int(route["to_location_runtime_id"])
		if from_id == location_runtime_id or to_id == location_runtime_id:
			var other_id := to_id if from_id == location_runtime_id else from_id
			var route_view := route.duplicate(true)
			route_view["other_location_runtime_id"] = other_id
			route_view["other_location_display_name"] = String(location_by_id.get(other_id, {}).get("display_name", ""))
			snapshot.adjacent_routes.append(route_view)
	for character: Dictionary in character_data:
		if int(character["location_runtime_id"]) == location_runtime_id:
			snapshot.characters.append(_character_list_dict(character, organization_by_id, location_by_id))
	var item_names := _definition_display_names(&"item_definitions", "item_id")
	for raw_item: Dictionary in _world_state.items.to_canonical_array():
		if int(raw_item["location_runtime_id"]) != location_runtime_id:
			continue
		var item := raw_item.duplicate(true)
		item["display_name"] = String(item_names.get(StringName(item["definition_id"]), item["definition_id"]))
		snapshot.dropped_items.append(item)
	snapshot.cell_abundance = String(cell.get("abundance", ""))
	snapshot.production_last_settled_sim_tick = int(cell.get("production_last_settled_sim_tick", 0))
	snapshot.immortal_rice_remainder = int(cell.get("immortal_rice_remainder", 0))
	snapshot.immortal_qi_remainder = int(cell.get("immortal_qi_remainder", 0))
	snapshot.item_production_progress_ticks = int(cell.get("item_production_progress_ticks", 0))
	var cell_storage_location_id := int(cell.get("storage_location_runtime_id", 0))
	snapshot.is_storage_location = cell_storage_location_id == location_runtime_id
	if snapshot.is_storage_location:
		for raw_item: Dictionary in _world_state.items.to_canonical_array():
			if int(raw_item["location_runtime_id"]) != location_runtime_id:
				continue
			if int(raw_item.get("owner_character_runtime_id", 0)) > 0:
				continue
			var item := raw_item.duplicate(true)
			item["display_name"] = String(item_names.get(StringName(item["definition_id"]), item["definition_id"]))
			snapshot.storage_items.append(item)
	return snapshot


func get_character_summaries() -> Array[RefCounted]:
	var result: Array[RefCounted] = []
	var map_data: Dictionary = _world_state.map_state.to_canonical_dict()
	var location_by_id := _index_by_runtime_id(map_data["locations"])
	var organization_by_id := _index_by_runtime_id(_world_state.organizations.to_canonical_array())
	var realm_names := _definition_display_names(&"realms", "realm_id")
	var path_names := _definition_display_names(&"paths", "path_id")
	for character: Dictionary in _world_state.characters.to_canonical_array():
		result.append(_make_character_summary(character, location_by_id, organization_by_id, realm_names, path_names))
	return result


func get_alive_character_count() -> int:
	var result := 0
	for runtime_id: int in _world_state.characters.get_runtime_ids():
		var character: Variant = _world_state.characters.get_character(runtime_id)
		if character != null and character.life_state == &"alive":
			result += 1
	return result


func get_character_detail(character_runtime_id: int) -> RefCounted:
	var character := _find_by_runtime_id(_world_state.characters.to_canonical_array(), character_runtime_id)
	if character.is_empty():
		return null
	var map_data: Dictionary = _world_state.map_state.to_canonical_dict()
	var snapshot := CHARACTER_DETAIL_SCRIPT.new()
	snapshot.summary = _make_character_summary(
		character,
		_index_by_runtime_id(map_data["locations"]),
		_index_by_runtime_id(_world_state.organizations.to_canonical_array()),
		_definition_display_names(&"realms", "realm_id"),
		_definition_display_names(&"paths", "path_id")
	)
	snapshot.birth_year_offset = int(character["birth_year"])
	snapshot.birth_lunar_month = int(character["birth_month"])
	snapshot.birth_is_leap_month = bool(character["birth_is_leap_month"])
	snapshot.birth_lunar_day = int(character["birth_day"])
	snapshot.cell_runtime_id = int(character["cell_runtime_id"])
	var cell := _find_by_runtime_id(map_data["cells"], snapshot.cell_runtime_id)
	snapshot.cell_display_name = String(cell.get("display_name", ""))
	snapshot.age_years = _calculate_age(character)
	var decision: Dictionary = character["decision_state"]
	var personality: Dictionary = decision["personality"]
	snapshot.personality_innate_base = personality["innate_base"].duplicate(true)
	snapshot.personality_persistent_shaping = personality["persistent_shaping"].duplicate(true)
	snapshot.personality_external_influence = personality["external_influence"].duplicate(true)
	snapshot.personality_effective = _effective_personality(personality)
	snapshot.relationship_count = decision["relationships"].size()
	snapshot.life_axis_definition_id = StringName(decision["life_axis_definition_id"])
	snapshot.life_axis_display_name = String(_definition_display_names(&"life_axes", "life_axis_id").get(snapshot.life_axis_definition_id, snapshot.life_axis_definition_id))
	snapshot.next_life_review_year_index = int(decision["next_life_review_year_index"])
	snapshot.next_life_review_month_sequence = int(decision["next_life_review_month_sequence"])
	var goal_names := _definition_display_names(&"long_term_goal_types", "goal_type_id")
	for raw_goal: Variant in decision["long_term_goals"]:
		var goal: Dictionary = raw_goal.duplicate(true)
		var goal_type_id := StringName(goal["goal_type_definition_id"])
		goal["display_name"] = String(goal_names.get(goal_type_id, goal_type_id))
		snapshot.long_term_goals.append(goal)
	var cognition: Dictionary = decision["cognition"]
	snapshot.known_character_runtime_ids.assign(cognition["known_character_runtime_ids"])
	snapshot.known_cell_runtime_ids.assign(cognition["known_cell_runtime_ids"])
	snapshot.known_location_runtime_ids.assign(cognition["known_location_runtime_ids"])
	snapshot.known_route_runtime_ids.assign(cognition["known_route_runtime_ids"])
	snapshot.known_organization_runtime_ids.assign(cognition["known_organization_runtime_ids"])
	snapshot.current_bottleneck_definition_id = StringName(decision["current_bottleneck_definition_id"])
	snapshot.current_bottleneck_runtime_id = int(decision["current_bottleneck_runtime_id"])
	snapshot.current_bottleneck_display_name = _bottleneck_display(snapshot.current_bottleneck_definition_id)
	snapshot.current_strategy_definition_id = StringName(decision["current_strategy_definition_id"])
	snapshot.current_strategy_runtime_id = int(decision["current_strategy_runtime_id"])
	var strategy_names := _definition_display_names(&"planning_strategies", "strategy_id")
	snapshot.current_strategy_display_name = String(strategy_names.get(snapshot.current_strategy_definition_id, snapshot.current_strategy_definition_id))
	for raw_bottleneck: Variant in decision["bottlenecks"]:
		var bottleneck: Dictionary = raw_bottleneck.duplicate(true)
		bottleneck["display_name"] = _bottleneck_display(StringName(bottleneck["definition_id"]))
		snapshot.bottlenecks.append(bottleneck)
	for raw_strategy: Variant in decision["strategies"]:
		var strategy: Dictionary = raw_strategy.duplicate(true)
		strategy["display_name"] = String(strategy_names.get(StringName(strategy["definition_id"]), strategy["definition_id"]))
		snapshot.strategies.append(strategy)
	for raw_step: Variant in decision["rolling_plan_steps"]:
		var step: Dictionary = raw_step.duplicate(true)
		step["created_calendar_display"] = _calendar_display(int(step["created_sim_tick"]))
		snapshot.rolling_plan_steps.append(step)
	for raw_commitment: Variant in decision["commitments"]:
		var commitment: Dictionary = raw_commitment.duplicate(true)
		commitment["period_start_calendar_display"] = _calendar_display(int(commitment["period_start_sim_tick"]))
		commitment["period_end_calendar_display"] = _calendar_display(int(commitment["period_end_sim_tick"]))
		snapshot.commitments.append(commitment)
	for raw_task_commitment: Variant in decision.get("organization_task_commitments", []):
		var task_commitment: Dictionary = raw_task_commitment.duplicate(true)
		task_commitment["accepted_calendar_display"] = _calendar_display(int(task_commitment["accepted_sim_tick"]))
		snapshot.organization_task_commitments.append(task_commitment)
	snapshot.foreground_job_runtime_id = int(decision["foreground_job_runtime_id"])
	for raw_job: Variant in decision["jobs"]:
		var job: Dictionary = raw_job.duplicate(true)
		job["created_calendar_display"] = _calendar_display(int(job["created_sim_tick"]))
		job["expected_completion_calendar_display"] = _calendar_display(int(job["expected_completion_sim_tick"]))
		snapshot.jobs.append(job)
		if int(job["runtime_id"]) == snapshot.foreground_job_runtime_id:
			snapshot.foreground_job = job.duplicate(true)
		if StringName(job["status"]) in [&"succeeded", &"failed", &"interrupted", &"cancelled"]:
			snapshot.most_recent_terminal_job = job.duplicate(true)
		if StringName(job["job_type"]) == &"wilderness_challenge" and StringName(job["status"]) in [&"succeeded", &"failed"]:
			snapshot.last_wilderness_challenge = job.duplicate(true)
	snapshot.last_job_scheduler_explanation = decision["last_job_scheduler_explanation"].duplicate(true)
	var vital: Dictionary = character["vital_state"]
	snapshot.health = int(vital["health"])
	snapshot.injury_severity = int(vital["injury_severity"])
	var cultivation: Dictionary = character["cultivation_state"]
	snapshot.substage_index = int(cultivation["substage_index"])
	snapshot.cultivation_progress_to_next_realm = int(cultivation["progress_to_next_realm"])
	snapshot.total_training_sim_ticks = int(cultivation["total_training_sim_ticks"])
	snapshot.immortal_rice_units = int(cultivation["immortal_rice_units"])
	snapshot.immortal_qi_units = int(cultivation["immortal_qi_units"])
	snapshot.remaining_lifespan_sim_ticks = int(cultivation["remaining_lifespan_sim_ticks"])
	snapshot.mastered_chapter_ids.assign(cultivation["mastered_chapter_ids"])
	var runtime_character: Variant = _world_state.characters.get_character(character_runtime_id)
	var stage_progress: Dictionary = _stage_books.progress(runtime_character)
	snapshot.stage_book_target_realm_id = StringName(stage_progress["next_realm_id"])
	snapshot.stage_book_target_realm_display_name = String(_definition_display_names(&"realms", "realm_id").get(snapshot.stage_book_target_realm_id, snapshot.stage_book_target_realm_id))
	snapshot.stage_book_pool_total = int(stage_progress["pool_total"])
	snapshot.stage_book_required_count = int(stage_progress["required_count"])
	snapshot.stage_book_mastered_count = int(stage_progress["mastered_count"])
	snapshot.stage_book_missing_chapter_ids.assign(stage_progress["missing_chapter_ids"])
	snapshot.stage_book_blocker_code = _stage_books.blocker_code(_world_state, runtime_character)
	snapshot.breakthrough_attempt_count = int(cultivation["breakthrough_attempt_count"])
	snapshot.last_breakthrough_result_code = StringName(cultivation["last_breakthrough_result_code"])
	snapshot.progression_history.assign(cultivation["progression_history"])
	snapshot.assigned_inheritance_item_runtime_id = int(cultivation["assigned_inheritance_item_runtime_id"])
	snapshot.assigned_inheritance_chapter_id = StringName(cultivation["assigned_inheritance_chapter_id"])
	snapshot.inheritance_assigned_sim_tick = int(cultivation["inheritance_assigned_sim_tick"])
	snapshot.died_sim_tick = int(character["died_sim_tick"])
	snapshot.death_cause_code = StringName(character["death_cause_code"])
	snapshot.estate_settled = bool(character["estate_settled"])
	var livelihood: Dictionary = character["livelihood_state"]
	snapshot.basic_resource_units = int(livelihood["basic_resource_units"])
	snapshot.target_resource_units = int(livelihood["target_resource_units"])
	snapshot.total_resource_units_gathered = int(livelihood["total_resource_units_gathered"])
	snapshot.social_interaction_count = int(livelihood["social_interaction_count"])
	snapshot.information_action_count = int(livelihood["information_action_count"])
	snapshot.routine_action_count = int(livelihood["routine_action_count"])
	snapshot.fallback_action_count = int(livelihood["fallback_action_count"])
	snapshot.last_livelihood_result_code = StringName(livelihood["last_result_code"])
	var item_names := _definition_display_names(&"item_definitions", "item_id")
	for raw_item: Dictionary in _world_state.items.to_canonical_array():
		if int(raw_item["owner_character_runtime_id"]) != character_runtime_id:
			continue
		var item := raw_item.duplicate(true)
		item["display_name"] = String(item_names.get(StringName(item["definition_id"]), item["definition_id"]))
		snapshot.owned_items.append(item)
	for raw_issue: Variant in decision["issues"]:
		var issue: Dictionary = raw_issue.duplicate(true)
		issue["display_name"] = _issue_type_display(StringName(issue["issue_type_id"]))
		issue["first_seen_calendar_display"] = _calendar_display(int(issue["first_seen_sim_tick"]))
		issue["last_seen_calendar_display"] = _calendar_display(int(issue["last_seen_sim_tick"]))
		issue["deadline_calendar_display"] = _calendar_display(int(issue["deadline_sim_tick"]))
		snapshot.issues.append(issue)
	snapshot.selected_issue_runtime_id = int(decision["selected_issue_runtime_id"])
	snapshot.last_planning_depth = StringName(decision["last_planning_depth"])
	snapshot.last_planning_month_index = int(decision["last_planning_month_index"])
	snapshot.last_decision_explanation = decision["last_decision_explanation"].duplicate(true)
	snapshot.last_strategy_planning = snapshot.last_decision_explanation.get("strategy_planning", {}).duplicate(true)
	for rejected: Dictionary in snapshot.last_strategy_planning.get("rejected_candidates", []):
		var strategy_id := StringName(rejected.get("strategy_id", ""))
		rejected["display_name"] = String(strategy_names.get(strategy_id, strategy_id))
	snapshot.replanning_pressure = int(decision["replanning_pressure"])
	snapshot.history_footprints = WORLD_HISTORY_SCRIPT.new().build_character_footprints(_world_state, character_runtime_id, 12)
	return snapshot


func get_organization_summaries() -> Array[RefCounted]:
	var result: Array[RefCounted] = []
	var character_by_id := _index_by_runtime_id(_world_state.characters.to_canonical_array())
	var location_by_id := _index_by_runtime_id(_world_state.map_state.to_canonical_dict()["locations"])
	for organization: Dictionary in _world_state.organizations.to_canonical_array():
		result.append(_make_organization_summary(organization, character_by_id, location_by_id))
	return result


func get_organization_detail(organization_runtime_id: int) -> RefCounted:
	var organization := _find_by_runtime_id(_world_state.organizations.to_canonical_array(), organization_runtime_id)
	if organization.is_empty():
		return null
	var character_by_id := _index_by_runtime_id(_world_state.characters.to_canonical_array())
	var map_data: Dictionary = _world_state.map_state.to_canonical_dict()
	var cell_by_id := _index_by_runtime_id(map_data["cells"])
	var location_by_id := _index_by_runtime_id(map_data["locations"])
	var item_by_id := _index_by_runtime_id(_world_state.items.to_canonical_array())
	var item_names := _definition_display_names(&"item_definitions", "item_id")
	var report_by_id := _index_by_runtime_id(organization.get("reports", []))
	var issue_by_id := _index_by_runtime_id(organization.get("issues", []))
	var decision_by_id := _index_by_runtime_id(organization.get("decisions", []))
	var reservation_by_id := _index_by_runtime_id(organization.get("reservations", []))
	var account_entry_by_id := _index_by_runtime_id(organization.get("task_account_entries", []))
	var snapshot := ORGANIZATION_DETAIL_SCRIPT.new()
	snapshot.summary = _make_organization_summary(organization, character_by_id, _index_by_runtime_id(map_data["locations"]))
	var position_by_runtime_id: Dictionary = {}
	for appointment: Dictionary in organization.get("position_appointments", []):
		var definition: Dictionary = _organization_authority.get_definition(StringName(appointment["position_definition_id"]))
		var holder: Dictionary = character_by_id.get(int(appointment["holder_character_runtime_id"]), {})
		var position_snapshot := {
			"allows_delegation": bool(definition.get("allows_delegation", false)),
			"display_name": String(definition.get("display_name", appointment["position_definition_id"])),
			"holder_character_runtime_id": int(appointment["holder_character_runtime_id"]),
			"holder_display_name": String(holder.get("display_name", "")),
			"management_support": int(definition.get("management_support", 0)),
			"permission_ids": _string_name_array_to_strings(_organization_authority.get_permission_ids(StringName(appointment["position_definition_id"]))),
			"position_definition_id": String(appointment["position_definition_id"]),
			"runtime_id": int(appointment["runtime_id"]),
			"status": String(appointment["status"]),
		}
		snapshot.positions.append(position_snapshot)
		position_by_runtime_id[int(appointment["runtime_id"])] = position_snapshot
	var organization_state: Variant = _world_state.organizations.get_organization(organization_runtime_id)
	var readable_report_ids: Dictionary = {}
	var readable_report_snapshot_by_id: Dictionary = {}
	for report_state: RefCounted in _organization_authority.get_readable_reports(organization_state, int(organization["manager_character_runtime_id"]), _world_state.absolute_sim_tick):
		readable_report_ids[report_state.runtime_id] = true
	for report: Dictionary in organization.get("reports", []):
		if not readable_report_ids.has(int(report["runtime_id"])):
			continue
		var reporter: Dictionary = character_by_id.get(int(report["reporter_character_runtime_id"]), {})
		var recipient: Dictionary = position_by_runtime_id.get(int(report["recipient_appointment_runtime_id"]), {})
		var report_snapshot := {
			"definition_id": String(report["definition_id"]),
			"delivered_sim_tick": int(report["delivered_sim_tick"]),
			"domain_id": String(report["domain_id"]),
			"expires_sim_tick": int(report["expires_sim_tick"]),
			"fact_summary_code": String(report["fact_summary_code"]),
			"recipient_position_display_name": String(recipient.get("display_name", "")),
			"reporter_display_name": String(reporter.get("display_name", "")),
			"runtime_id": int(report["runtime_id"]),
			"status": String(report["status"]),
			"subject_kind": String(report["subject_kind"]),
			"subject_runtime_id": int(report["subject_runtime_id"]),
		}
		snapshot.reports.append(report_snapshot)
		readable_report_snapshot_by_id[int(report["runtime_id"])] = report_snapshot
	snapshot.readable_report_count = snapshot.reports.size()
	for issue: Dictionary in organization.get("issues", []):
		if String(issue.get("status", "")) not in ["new", "in_progress", "deferred"]:
			continue
		var source_reports: Array[Dictionary] = []
		for raw_report_id: Variant in issue.get("source_report_runtime_ids", []):
			var report_id := int(raw_report_id)
			if readable_report_ids.has(report_id):
				source_reports.append(Dictionary(readable_report_snapshot_by_id[report_id]).duplicate(true))
		snapshot.issues.append({
			"domain_id": String(issue.get("domain_id", "")),
			"eligible_candidates": issue.get("eligible_candidates", []).duplicate(true),
			"evidence": issue.get("evidence", {}).duplicate(true),
			"issue_type_id": String(issue.get("issue_type_id", "")),
			"manager_explanation": issue.get("manager_explanation", {}).duplicate(true),
			"priority_tier": String(issue.get("priority_tier", "")),
			"rejected_candidates": issue.get("rejected_candidates", []).duplicate(true),
			"runtime_id": int(issue.get("runtime_id", 0)),
			"source_reports": source_reports,
			"status": String(issue.get("status", "")),
			"subject_kind": String(issue.get("subject_kind", "")),
			"subject_runtime_id": int(issue.get("subject_runtime_id", 0)),
		})
	var affair_review: Dictionary = organization.get("last_affair_review", {})
	snapshot.affair_domain_reviews.assign(affair_review.get("domain_reviews", []))
	var decision_review: Dictionary = organization.get("last_decision_review", {})
	snapshot.decision_rejection_reasons.assign(decision_review.get("rejection_reasons", []))
	for decision: Dictionary in organization.get("decisions", []):
		var approver: Dictionary = character_by_id.get(int(decision.get("approver_character_runtime_id", 0)), {})
		var management_job_status := ""
		for job: Dictionary in approver.get("decision_state", {}).get("jobs", []):
			if int(job.get("runtime_id", 0)) == int(decision.get("management_job_runtime_id", 0)):
				management_job_status = String(job.get("status", ""))
				break
		snapshot.decisions.append({
			"approver_display_name": String(approver.get("display_name", "")),
			"budget_amount": int(decision.get("budget_amount", 0)),
			"candidate_id": String(decision.get("candidate_id", "")),
			"decision_type": String(decision.get("decision_type", "")),
			"management_job_runtime_id": int(decision.get("management_job_runtime_id", 0)),
			"management_job_status": management_job_status,
			"permission_basis_ids": decision.get("permission_basis_ids", []).duplicate(),
			"reservation_runtime_ids": decision.get("reservation_runtime_ids", []).duplicate(),
			"runtime_id": int(decision.get("runtime_id", 0)),
			"source_issue_runtime_id": int(decision.get("source_issue_runtime_id", 0)),
			"status": String(decision.get("status", "")),
		})
	for reservation: Dictionary in organization.get("reservations", []):
		snapshot.reservations.append(reservation.duplicate(true))
	var slot_by_runtime_id: Dictionary = {}
	for slot: Dictionary in organization.get("task_participant_slots", []):
		var slot_snapshot := slot.duplicate(true)
		var eligible_names: Array[String] = []
		for raw_character_id: Variant in slot.get("eligible_character_runtime_ids", []):
			eligible_names.append(String(character_by_id.get(int(raw_character_id), {}).get("display_name", "")))
		slot_snapshot["eligible_character_display_names"] = eligible_names
		snapshot.task_participant_slots.append(slot_snapshot)
		slot_by_runtime_id[int(slot.get("runtime_id", 0))] = slot_snapshot
	var commitment_by_task_id: Dictionary = {}
	var jobs_by_task_id: Dictionary = {}
	for character: Dictionary in character_by_id.values():
		for commitment: Dictionary in character.get("decision_state", {}).get("organization_task_commitments", []):
			var task_id := int(commitment.get("organization_task_runtime_id", 0))
			var commitment_snapshot := commitment.duplicate(true)
			commitment_snapshot["character_display_name"] = String(character.get("display_name", ""))
			commitment_by_task_id[task_id] = commitment_snapshot
		for job: Dictionary in character.get("decision_state", {}).get("jobs", []):
			var task_id := int(job.get("source_organization_task_runtime_id", 0))
			if task_id <= 0:
				continue
			if not jobs_by_task_id.has(task_id):
				jobs_by_task_id[task_id] = [] as Array[Dictionary]
			var job_snapshot := job.duplicate(true)
			job_snapshot["actor_display_name"] = String(character.get("display_name", ""))
			job_snapshot["origin_location_display_name"] = String(location_by_id.get(int(job.get("origin_location_runtime_id", 0)), {}).get("display_name", ""))
			job_snapshot["target_location_display_name"] = String(location_by_id.get(int(job.get("target_location_runtime_id", 0)), {}).get("display_name", ""))
			(jobs_by_task_id[task_id] as Array[Dictionary]).append(job_snapshot)
	for task: Dictionary in organization.get("tasks", []):
		var task_runtime_id := int(task.get("runtime_id", 0))
		var publisher: Dictionary = character_by_id.get(int(task.get("publisher_character_runtime_id", 0)), {})
		var task_slots: Array[Dictionary] = []
		for raw_slot_id: Variant in task.get("participant_slot_runtime_ids", []):
			var task_slot: Dictionary = slot_by_runtime_id.get(int(raw_slot_id), {})
			if not task_slot.is_empty():
				task_slots.append(task_slot.duplicate(true))
		var source_decision: Dictionary = decision_by_id.get(int(task.get("source_decision_runtime_id", 0)), {}).duplicate(true)
		var source_issue: Dictionary = issue_by_id.get(int(source_decision.get("source_issue_runtime_id", 0)), {}).duplicate(true)
		var source_reports: Array[Dictionary] = []
		for raw_report_id: Variant in source_issue.get("source_report_runtime_ids", []):
			var source_report: Dictionary = report_by_id.get(int(raw_report_id), {})
			if not source_report.is_empty():
				source_reports.append(source_report.duplicate(true))
		var causal_reservations: Array[Dictionary] = []
		for raw_reservation_id: Variant in source_decision.get("reservation_runtime_ids", []):
			var reservation: Dictionary = reservation_by_id.get(int(raw_reservation_id), {})
			if not reservation.is_empty():
				causal_reservations.append(reservation.duplicate(true))
		var task_entries: Array[Dictionary] = []
		for raw_entry_id: Variant in task.get("account_entry_runtime_ids", []):
			var account_entry: Dictionary = account_entry_by_id.get(int(raw_entry_id), {})
			if not account_entry.is_empty():
				task_entries.append(account_entry.duplicate(true))
		var target_item: Dictionary = item_by_id.get(int(task.get("target_item_runtime_id", 0)), {}).duplicate(true)
		if not target_item.is_empty():
			target_item["display_name"] = String(item_names.get(StringName(target_item.get("definition_id", "")), target_item.get("definition_id", "")))
			target_item["location_display_name"] = String(location_by_id.get(int(target_item.get("location_runtime_id", 0)), {}).get("display_name", ""))
			target_item["owner_display_name"] = String(character_by_id.get(int(target_item.get("owner_character_runtime_id", 0)), {}).get("display_name", ""))
		var task_snapshot := {
			"authorized_reservation_runtime_ids": task.get("authorized_reservation_runtime_ids", []).duplicate(),
			"base_contribution_points": int(task.get("base_contribution_points", 0)),
			"base_merit_value": int(task.get("base_merit_value", 0)),
			"closed_sim_tick": int(task.get("closed_sim_tick", -1)),
			"created_sim_tick": int(task.get("created_sim_tick", 0)),
			"deadline_sim_tick": int(task.get("deadline_sim_tick", -1)),
			"delivered_sim_tick": int(task.get("delivered_sim_tick", -1)),
			"account_entry_runtime_ids": task.get("account_entry_runtime_ids", []).duplicate(),
			"commitment": commitment_by_task_id.get(task_runtime_id, {}).duplicate(true),
			"execution_jobs": (jobs_by_task_id.get(task_runtime_id, []) as Array).duplicate(true),
			"objective_code": String(task.get("objective_code", "")),
			"outcome_evaluation": task.get("outcome_evaluation", {}).duplicate(true),
			"participant_slots": task_slots,
			"permission_basis_ids": task.get("permission_basis_ids", []).duplicate(),
			"publication_mode": String(task.get("publication_mode", "")),
			"published_sim_tick": int(task.get("published_sim_tick", -1)),
			"publisher_display_name": String(publisher.get("display_name", "")),
			"runtime_id": task_runtime_id,
			"responsibility_evaluation": task.get("responsibility_evaluation", {}).duplicate(true),
			"source_decision_runtime_id": int(task.get("source_decision_runtime_id", 0)),
			"source_location_runtime_id": int(task.get("source_location_runtime_id", 0)),
			"source_location_display_name": String(location_by_id.get(int(task.get("source_location_runtime_id", 0)), {}).get("display_name", "")),
			"status": String(task.get("status", "")),
			"target_item": target_item,
			"target_item_runtime_id": int(task.get("target_item_runtime_id", 0)),
			"target_location_runtime_id": int(task.get("target_location_runtime_id", 0)),
			"target_location_display_name": String(location_by_id.get(int(task.get("target_location_runtime_id", 0)), {}).get("display_name", "")),
			"task_type": String(task.get("task_type", "")),
			"template_id": String(task.get("template_id", "")),
			"causal_chain": {
				"source_reports": source_reports,
				"source_issue": source_issue,
				"source_decision": source_decision,
				"reservations": causal_reservations,
				"commitment": commitment_by_task_id.get(task_runtime_id, {}).duplicate(true),
				"execution_jobs": (jobs_by_task_id.get(task_runtime_id, []) as Array).duplicate(true),
				"target_item": target_item.duplicate(true),
				"outcome_evaluation": task.get("outcome_evaluation", {}).duplicate(true),
				"responsibility_evaluation": task.get("responsibility_evaluation", {}).duplicate(true),
				"account_entries": task_entries,
			},
		}
		snapshot.tasks.append(task_snapshot)
		if StringName(task.get("status", "")) in [&"draft", &"published", &"delivered", &"responding", &"in_progress"]:
			snapshot.active_tasks.append(task_snapshot.duplicate(true))
		else:
			snapshot.historical_tasks.append(task_snapshot.duplicate(true))
	var task_review: Dictionary = organization.get("last_task_review", {})
	snapshot.task_rejection_reasons.assign(task_review.get("rejection_reasons", []))
	snapshot.merit_value_by_character = organization.get("merit_value_by_character", {}).duplicate(true)
	snapshot.contribution_points_by_character = organization.get("contribution_points_by_character", {}).duplicate(true)
	snapshot.task_account_entries.assign(organization.get("task_account_entries", []))
	snapshot.last_recruitment_review = organization.get("last_recruitment_review", {}).duplicate(true)
	for raw_id: Variant in organization["member_character_runtime_ids"]:
		var member: Dictionary = character_by_id.get(int(raw_id), {})
		if not member.is_empty():
			snapshot.members.append({"display_name": member["display_name"], "runtime_id": int(raw_id)})
	for raw_id: Variant in organization["territory_cell_runtime_ids"]:
		var territory_cell: Dictionary = cell_by_id.get(int(raw_id), {})
		if not territory_cell.is_empty():
			snapshot.territory_cells.append({
				"abundance": territory_cell["abundance"], "display_name": territory_cell["display_name"],
				"immortal_qi_remainder": territory_cell.get("immortal_qi_remainder", 0),
				"immortal_rice_remainder": territory_cell.get("immortal_rice_remainder", 0),
				"item_production_progress_ticks": territory_cell.get("item_production_progress_ticks", 0),
				"production_last_settled_sim_tick": territory_cell.get("production_last_settled_sim_tick", 0),
				"runtime_id": int(raw_id), "storage_location_runtime_id": territory_cell.get("storage_location_runtime_id", 0),
				"x": territory_cell["x"], "y": territory_cell["y"],
			})
	snapshot.resources = organization["resources"].duplicate(true)
	snapshot.task_quota_usage = organization.get("task_quota_usage", {}).duplicate(true)
	snapshot.task_quota_quarter_key = String(organization.get("task_quota_quarter_key", ""))
	# 3C 任务配额：各档位本季上限 = ceil(领地块数 × 每格 permille / 1000)，供 UI 展示
	var territory_cell_count: int = organization["territory_cell_runtime_ids"].size()
	if _config_catalog != null:
		for row: Dictionary in _config_catalog.get_csv_rows(&"organization_task_quotas"):
			var quota_tier_id := StringName(row["quota_tier"])
			var permille: int = int(row["quota_per_cell_permille"])
			snapshot.task_quota_capacity[String(quota_tier_id)] = (territory_cell_count * permille + 999) / 1000
	return snapshot


func get_month_summary(month_index: int) -> RefCounted:
	var snapshot := MONTH_SUMMARY_SCRIPT.new()
	snapshot.month_index = month_index
	for event: Dictionary in _world_state.event_store.to_canonical_array():
		var payload: Dictionary = event["structured_payload"]
		var event_month: int = int(payload.get("month_index", payload.get("completed_month_index", -1)))
		if event_month != month_index:
			continue
		snapshot.event_count += 1
		var event_type := String(event["event_type"])
		if event_type == "month_started":
			snapshot.status = &"running"
			snapshot.start_sim_tick = int(payload.get("month_start_sim_tick", 0))
		elif event_type == "simulation_phase_completed" or event_type == "simulation_phase_failed":
			snapshot.phase_results.append({
				"event_id": event["event_id"], "phase_id": payload.get("phase_id", ""),
				"phase_index": payload.get("phase_index", 0), "status": "failed" if event_type.ends_with("failed") else "completed",
			})
			if event_type.ends_with("failed"):
				snapshot.error_count += 1
		elif event_type == "orchestration_error":
			snapshot.error_count += 1
			snapshot.status = &"failed"
		elif event_type == "month_completed":
			snapshot.status = &"completed"
			snapshot.end_sim_tick = int(payload.get("reached_sim_tick", 0))
	return snapshot


func get_formatted_event_log(limit: int = 32) -> PackedStringArray:
	var result := PackedStringArray()
	for event: DomainEvent in _world_state.event_store.get_recent_events(limit):
		result.append(_format_event(event))
	return result


func get_world_event_feed(months: int = 12) -> RefCounted:
	var safe_months := clampi(months, 1, 120)
	var snapshot := WORLD_EVENT_FEED_SCRIPT.new()
	snapshot.requested_months = safe_months
	snapshot.current_month_index = _world_state.flow_state.month_index
	snapshot.cutoff_sim_tick = _history_cutoff_tick(safe_months)
	var map_data: Dictionary = _world_state.map_state.to_canonical_dict()
	var location_by_id := _index_by_runtime_id(map_data["locations"])
	var character_data: Array[Dictionary] = _world_state.characters.to_canonical_array()
	var character_by_id := _index_by_runtime_id(character_data)
	for character: Dictionary in character_data:
		var decision: Dictionary = character["decision_state"]
		for raw_job: Variant in decision["jobs"]:
			var job: Dictionary = raw_job
			var entry: Dictionary = _job_activity_entry(character, job, location_by_id, character_by_id)
			if entry.is_empty() or int(entry["sim_tick"]) < snapshot.cutoff_sim_tick:
				continue
			# 世界要闻语义（2026-08-10 选B修正）：只收录显著事件（important/critical），
			# routine/general 行为完成不进入世界要闻，避免要闻被日常记录淹没、重复指纹爆表。
			if StringName(entry["importance"]) == &"general":
				continue
			snapshot.entries.append(entry)
	_append_system_event_entries(snapshot.entries, snapshot.cutoff_sim_tick)
	_append_organization_event_entries(snapshot.entries, snapshot.cutoff_sim_tick, character_by_id)
	# 世界要闻语义（2026-08-10 选B修正）：同指纹（角色+行为+标题）只保留最新一条，
	# 避免同一角色反复完成同一显著行为（如多次疗伤）把要闻刷成重复标语。
	snapshot.entries = _collapse_duplicate_feed_entries(snapshot.entries)
	_sort_activity_entries(snapshot.entries)
	if snapshot.entries.size() > 300:
		snapshot.entries.resize(300)
	for entry: Dictionary in snapshot.entries:
		match StringName(entry["importance"]):
			&"critical": snapshot.critical_count += 1
			&"important": snapshot.important_count += 1
			_: snapshot.focus_general_count += 1
	return snapshot


func get_character_activity_history(character_runtime_id: int, months: int = 12) -> RefCounted:
	var character := _find_by_runtime_id(_world_state.characters.to_canonical_array(), character_runtime_id)
	if character.is_empty():
		return null
	var snapshot := CHARACTER_ACTIVITY_HISTORY_SCRIPT.new()
	snapshot.character_runtime_id = character_runtime_id
	snapshot.character_display_name = String(character["display_name"])
	snapshot.is_focus_character = bool(character["is_focus_character"])
	snapshot.requested_months = clampi(months, 1, 120)
	snapshot.cutoff_sim_tick = _history_cutoff_tick(snapshot.requested_months)
	var map_data: Dictionary = _world_state.map_state.to_canonical_dict()
	var location_by_id := _index_by_runtime_id(map_data["locations"])
	var character_by_id := _index_by_runtime_id(_world_state.characters.to_canonical_array())
	for raw_job: Variant in character["decision_state"]["jobs"]:
		var entry := _job_activity_entry(character, raw_job, location_by_id, character_by_id)
		if not entry.is_empty() and (int(entry["sim_tick"]) >= snapshot.cutoff_sim_tick or StringName(raw_job["status"]) == &"running"):
			snapshot.entries.append(entry)
	_sort_activity_entries(snapshot.entries)
	if snapshot.entries.size() > 200:
		snapshot.entries.resize(200)
	return snapshot


func _history_cutoff_tick(months: int) -> int:
	var target_month := maxi(0, _world_state.flow_state.month_index - months)
	if target_month <= 0:
		return 0
	for event: Dictionary in _world_state.event_store.to_canonical_array():
		if event["event_type"] == "month_started" and int(event["structured_payload"].get("month_index", -1)) == target_month:
			return int(event["world_tick"])
	return 0


func _job_activity_entry(character: Dictionary, job: Dictionary, location_by_id: Dictionary, character_by_id: Dictionary) -> Dictionary:
	var status := StringName(job["status"])
	if status not in [&"running", &"succeeded", &"failed", &"interrupted", &"cancelled"]:
		return {}
	var job_type := StringName(job["job_type"])
	var result_code := StringName(job.get("result_code", ""))
	var sim_tick: int = int(job["created_sim_tick"]) if status == &"running" else int(job["last_update_sim_tick"])
	var importance := _job_importance(character, job)
	var action_name := _job_action_display(job_type)
	var status_text := _activity_status_display(status)
	var description := _job_activity_description(job, location_by_id, character_by_id)
	return {
		"actor_display_name": String(character["display_name"]),
		"actor_runtime_id": int(character["runtime_id"]),
		"calendar_display": _calendar_display(sim_tick),
		"description": description,
		"importance": String(importance),
		"is_focus_character": bool(character["is_focus_character"]),
		"job_runtime_id": int(job["runtime_id"]),
		"job_type": String(job_type),
		"result_code": String(result_code),
		"sim_tick": sim_tick,
		"status": String(status),
		"status_display": status_text,
		"title": "%s%s" % [status_text, action_name],
	}


func _job_importance(character: Dictionary, job: Dictionary) -> StringName:
	var result := StringName(job.get("result_code", ""))
	var status := StringName(job["status"])
	var job_type := StringName(job["job_type"])
	if result in [&"challenge_failed_dead", &"owner_died"] or (StringName(character["life_state"]) == &"dead" and job_type == &"wilderness_challenge"):
		return &"critical"
	if job_type in [&"wilderness_challenge", &"recover"] or status in [&"failed", &"interrupted"]:
		return &"important"
	return &"general"


func _job_activity_description(job: Dictionary, location_by_id: Dictionary, character_by_id: Dictionary) -> String:
	var job_type := StringName(job["job_type"])
	var status := StringName(job["status"])
	var result := String(job.get("result_code", ""))
	match job_type:
		&"move":
			var origin: Dictionary = location_by_id.get(int(job["origin_location_runtime_id"]), {})
			var target: Dictionary = location_by_id.get(int(job["target_location_runtime_id"]), {})
			return "%s → %s；进度%d/%d；结果%s" % [origin.get("display_name", "未知地点"), target.get("display_name", "未知地点"), job["progress"], job["workload"], _job_result_display(StringName(result))]
		&"wilderness_challenge":
			var audit: Dictionary = job.get("resolution_audit", {})
			return "%s；战力%d/难度%d；随机%s；健康%d→%d；伤势%d→%d；产出%s；掉落%s" % [
				_job_result_display(StringName(result)), audit.get("power", 0), audit.get("difficulty", 0),
				"未抽取" if int(audit.get("raw_roll", -1)) < 0 else str(audit.get("raw_roll")),
				audit.get("input_health", 0), audit.get("output_health", 0), audit.get("input_injury_severity", 0), audit.get("output_injury_severity", 0),
				str(audit.get("created_item_runtime_ids", [])), str(audit.get("dropped_item_runtime_ids", [])),
			]
		&"recover": return "恢复伤势；进度%d/%d；结果%s" % [job["progress"], job["workload"], _job_result_display(StringName(result))]
		&"gather_resource": return "获取基础资源；结果%s" % _job_result_display(StringName(result))
		&"socialize", &"information":
			var target_character: Dictionary = character_by_id.get(int(job["target_character_runtime_id"]), {})
			return "对象：%s；结果%s" % [target_character.get("display_name", "无指定对象"), _job_result_display(StringName(result))]
		_:
			if status == &"running": return "正在进行；进度%d/%d（%.1f%%）" % [job["progress"], job["workload"], 100.0 * int(job["progress"]) / maxi(1, int(job["workload"]))]
			return "投入%d/%d；结果%s%s" % [job["progress"], job["workload"], _job_result_display(StringName(result)), "；中断原因%s" % job["interrupt_reason_code"] if not String(job["interrupt_reason_code"]).is_empty() else ""]


func _append_system_event_entries(entries: Array[Dictionary], cutoff_tick: int) -> void:
	for event: Dictionary in _world_state.event_store.to_canonical_array():
		var event_type := StringName(event["event_type"])
		if int(event["world_tick"]) < cutoff_tick or event_type not in [&"world_bootstrapped", &"orchestration_error", &"simulation_phase_failed", &"command_rejected"]:
			continue
		var importance := &"critical" if event_type != &"world_bootstrapped" else &"important"
		entries.append({
			"actor_display_name": "世界系统", "actor_runtime_id": 0,
			"calendar_display": _calendar_display(int(event["world_tick"])),
			"description": _format_event(_world_state.event_store.get_event(int(event["event_id"]))),
			"importance": String(importance), "is_focus_character": false,
			"job_runtime_id": 0, "job_type": "system", "result_code": event["result_code"],
			"sim_tick": int(event["world_tick"]), "status": "recorded", "status_display": "记录", "title": _system_event_title(event_type),
		})


func _append_organization_event_entries(entries: Array[Dictionary], cutoff_tick: int, character_by_id: Dictionary) -> void:
	const IMPORTANT_ORGANIZATION_EVENTS: Array[StringName] = [
		&"organization_issue_created", &"organization_decision_drafted", &"organization_decision_activated",
		&"organization_task_published", &"organization_task_response_recorded", &"organization_task_stance_selected",
		&"organization_task_item_picked_up", &"organization_task_completed", &"organization_task_evaluated",
		&"territory_claimed", &"cultivation_progression_resolved", &"character_died",
		&"newcomer_entered_world", &"newcomer_joined_organization", &"technique_inheritance_assigned", &"recruitment_batch_completed",
	]
	for event: Dictionary in _world_state.event_store.to_canonical_array():
		var event_type := StringName(event["event_type"])
		if int(event["world_tick"]) < cutoff_tick or event_type not in IMPORTANT_ORGANIZATION_EVENTS:
			continue
		var payload: Dictionary = event["structured_payload"]
		var actor_runtime_id := int(payload.get("character_runtime_id", 0))
		if actor_runtime_id <= 0 and not event.get("actor_ids", []).is_empty():
			actor_runtime_id = int(event["actor_ids"][0])
		var actor: Dictionary = character_by_id.get(actor_runtime_id, {})
		var task_runtime_id := int(payload.get("task_runtime_id", 0))
		var task: Variant = _world_state.organizations.get_task(task_runtime_id) if task_runtime_id > 0 else null
		var organization: Variant = null if task == null else _world_state.organizations.get_organization(task.organization_runtime_id)
		if organization == null and int(payload.get("organization_runtime_id", 0)) > 0:
			organization = _world_state.organizations.get_organization(int(payload["organization_runtime_id"]))
		entries.append({
			"actor_display_name": String(actor.get("display_name", "宗门系统")),
			"actor_runtime_id": actor_runtime_id,
			"calendar_display": _calendar_display(int(event["world_tick"])),
			"description": _format_event(_world_state.event_store.get_event(int(event["event_id"]))),
			"event_id": int(event["event_id"]),
			"event_type": String(event_type),
			"importance": "important",
			"is_focus_character": bool(actor.get("is_focus_character", false)),
			"job_runtime_id": int(event["event_id"]),
			"job_type": "organization_event",
			"organization_display_name": "" if organization == null else organization.display_name,
			"organization_runtime_id": 0 if organization == null else organization.runtime_id,
			"result_code": event["result_code"],
			"sim_tick": int(event["world_tick"]),
			"status": "recorded",
			"status_display": "记录",
			"task_runtime_id": task_runtime_id,
			"title": _organization_event_title(event_type, String(event["result_code"]), payload),
		})


func _sort_activity_entries(entries: Array[Dictionary]) -> void:
	entries.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		if int(left["sim_tick"]) != int(right["sim_tick"]): return int(left["sim_tick"]) > int(right["sim_tick"])
		var rank := {"critical": 0, "important": 1, "general": 2}
		if rank[left["importance"]] != rank[right["importance"]]: return rank[left["importance"]] < rank[right["importance"]]
		if int(left["actor_runtime_id"]) != int(right["actor_runtime_id"]): return int(left["actor_runtime_id"]) < int(right["actor_runtime_id"])
		return int(left["job_runtime_id"]) > int(right["job_runtime_id"])
	)


func _collapse_duplicate_feed_entries(entries: Array[Dictionary]) -> Array[Dictionary]:
	var best_by_fp: Dictionary = {}
	for entry: Dictionary in entries:
		var fp := "%s|%s|%s" % [entry.get("actor_runtime_id", 0), entry.get("job_type", ""), entry.get("title", "")]
		var existing: Dictionary = best_by_fp.get(fp, {})
		if existing.is_empty() or int(entry["sim_tick"]) > int(existing["sim_tick"]):
			best_by_fp[fp] = entry
	var result: Array[Dictionary] = []
	for value: Dictionary in best_by_fp.values():
		result.append(value)
	return result


func _job_action_display(job_type: StringName) -> String:
	match job_type:
		&"cultivate": return "修炼"
		&"move": return "移动"
		&"recover": return "伤势恢复"
		&"gather_resource": return "资源获取"
		&"socialize": return "社交"
		&"information": return "信息整理"
		&"routine": return "日常行动"
		&"wilderness_challenge": return "野外挑战"
		&"study_technique": return "研读功法"
		&"write_technique": return "撰写功法"
		&"substage_breakthrough": return "小阶段突破"
		&"realm_breakthrough": return "大境界突破"
	return String(job_type)


func _activity_status_display(status: StringName) -> String:
	match status:
		&"running": return "正在"
		&"succeeded": return "完成"
		&"failed": return "失败"
		&"interrupted": return "中断"
		&"cancelled": return "取消"
	return String(status)


func _job_result_display(result: StringName) -> String:
	match result:
		&"": return "尚无"
		&"challenge_victory": return "挑战胜利"
		&"challenge_retreated": return "主动撤退"
		&"challenge_failed_injured": return "挑战失败受伤"
		&"challenge_failed_dead": return "挑战失败死亡"
		&"recovery_completed": return "恢复完成"
		&"movement_completed": return "抵达目标"
		&"cultivation_cycle_completed": return "修炼周期完成"
		&"basic_resource_gathered": return "资源获取完成"
		&"social_interaction_completed": return "社交完成"
		&"information_action_completed": return "打听到新消息"
		&"information_nothing_new": return "打听无所获"
		&"routine_completed": return "日常行动完成"
		&"fallback_routine_completed": return "保底日常完成"
		&"owner_died": return "人物死亡而取消"
		&"technique_chapter_mastered": return "掌握功法卷章"
		&"technique_learning_failed": return "研读未能掌握"
		&"technique_manual_written": return "功法书写完成"
		&"substage_breakthrough_succeeded": return "小阶段突破成功"
		&"realm_breakthrough_succeeded": return "大境界突破成功"
		&"breakthrough_failed_injured": return "突破失败受伤"
		&"realm_breakthrough_failed_fatal": return "突破失败身亡"
	return String(result)


func _system_event_title(event_type: StringName) -> String:
	match event_type:
		&"world_bootstrapped": return "世界建局完成"
		&"orchestration_error": return "模拟编排错误"
		&"simulation_phase_failed": return "模拟阶段失败"
		&"command_rejected": return "命令被拒绝"
	return String(event_type)


func _organization_event_title(event_type: StringName, result_code: String = "", payload: Dictionary = {}) -> String:
	if event_type == &"cultivation_progression_resolved":
		match StringName(result_code):
			&"substage_breakthrough_succeeded": return "人物小阶段突破成功"
			&"realm_breakthrough_succeeded": return "人物大境界突破成功"
			&"breakthrough_failed_injured": return "人物突破失败受伤"
			&"technique_chapter_mastered": return "人物掌握功法卷章%s" % String(payload.get("chapter_id", ""))
			&"technique_manual_written": return "人物写出功法书"
		return "人物修炼进展"
	match event_type:
		&"organization_issue_created": return "宗门议题形成"
		&"organization_decision_drafted": return "宗门决议草拟"
		&"organization_decision_activated": return "宗门决议激活"
		&"organization_task_published": return "宗门任务发布"
		&"organization_task_response_recorded": return "人物回应任务"
		&"organization_task_stance_selected": return "人物选择执行立场"
		&"organization_task_item_picked_up": return "任务物品领取"
		&"organization_task_completed": return "宗门任务交付"
		&"organization_task_evaluated": return "宗门任务评价记账"
		&"territory_production_settled": return "宗门领地产出结算"
		&"territory_claimed": return "宗门建立新领地"
		&"cultivation_progression_resolved": return "人物修炼进展"
		&"character_died": return "人物死亡结算"
		&"newcomer_entered_world": return "胎息新人进入世界"
		&"newcomer_joined_organization": return "新人投奔宗门"
		&"technique_inheritance_assigned": return "新人获得传承机会"
		&"recruitment_batch_completed": return "五年补员批次完成"
	return String(event_type)


func _index_by_runtime_id(values: Array) -> Dictionary:
	var result: Dictionary = {}
	for value: Dictionary in values:
		result[int(value["runtime_id"])] = value
	return result


func _find_by_runtime_id(values: Array, runtime_id: int) -> Dictionary:
	for value: Dictionary in values:
		if int(value["runtime_id"]) == runtime_id:
			return value
	return {}


func _get_base_cell_ids(organizations: Array[Dictionary], locations: Array) -> Dictionary:
	var result: Dictionary = {}
	var location_by_id := _index_by_runtime_id(locations)
	for organization: Dictionary in organizations:
		var base_location: Dictionary = location_by_id.get(int(organization["base_location_runtime_id"]), {})
		if not base_location.is_empty():
			result[int(base_location["cell_runtime_id"])] = true
	return result


func _make_cell_summary(cell: Dictionary, organization_by_id: Dictionary, character_count_by_cell: Dictionary, base_cell_ids: Dictionary) -> RefCounted:
	var snapshot := MAP_CELL_SUMMARY_SCRIPT.new()
	snapshot.runtime_id = int(cell["runtime_id"])
	snapshot.definition_id = StringName(cell["definition_id"])
	snapshot.display_name = String(cell["display_name"])
	snapshot.x = int(cell["x"])
	snapshot.y = int(cell["y"])
	snapshot.abundance = StringName(cell["abundance"])
	snapshot.owner_organization_runtime_id = int(cell["owner_organization_runtime_id"])
	var owner: Dictionary = organization_by_id.get(snapshot.owner_organization_runtime_id, {})
	snapshot.owner_organization_name = String(owner.get("display_name", ""))
	snapshot.location_count = cell["location_runtime_ids"].size()
	snapshot.character_count = int(character_count_by_cell.get(snapshot.runtime_id, 0))
	snapshot.has_organization_base = base_cell_ids.has(snapshot.runtime_id)
	return snapshot


func _location_summary_dict(location: Dictionary) -> Dictionary:
	return {
		"definition_id": location["definition_id"],
		"display_name": location["display_name"],
		"is_primary": location["is_primary"],
		"location_type": location["location_type"],
		"runtime_id": location["runtime_id"],
	}


func _character_list_dict(character: Dictionary, organization_by_id: Dictionary, location_by_id: Dictionary) -> Dictionary:
	var organization: Dictionary = organization_by_id.get(int(character["organization_runtime_id"]), {})
	var location: Dictionary = location_by_id.get(int(character["location_runtime_id"]), {})
	return {
		"definition_id": character["definition_id"],
		"display_name": character["display_name"],
		"location_display_name": location.get("display_name", ""),
		"organization_display_name": organization.get("display_name", ""),
		"realm_definition_id": character["realm_definition_id"],
		"runtime_id": character["runtime_id"],
	}


func _make_character_summary(character: Dictionary, location_by_id: Dictionary, organization_by_id: Dictionary, realm_names: Dictionary, path_names: Dictionary) -> RefCounted:
	var snapshot := CHARACTER_SUMMARY_SCRIPT.new()
	snapshot.runtime_id = int(character["runtime_id"])
	snapshot.definition_id = StringName(character["definition_id"])
	snapshot.display_name = String(character["display_name"])
	snapshot.realm_definition_id = StringName(character["realm_definition_id"])
	snapshot.realm_display_name = String(realm_names.get(snapshot.realm_definition_id, snapshot.realm_definition_id))
	snapshot.path_definition_id = StringName(character["path_definition_id"])
	snapshot.path_display_name = String(path_names.get(snapshot.path_definition_id, snapshot.path_definition_id))
	snapshot.life_state = StringName(character["life_state"])
	snapshot.location_runtime_id = int(character["location_runtime_id"])
	var location: Dictionary = location_by_id.get(snapshot.location_runtime_id, {})
	snapshot.location_display_name = String(location.get("display_name", ""))
	snapshot.organization_runtime_id = int(character["organization_runtime_id"])
	var organization: Dictionary = organization_by_id.get(snapshot.organization_runtime_id, {})
	snapshot.organization_display_name = String(organization.get("display_name", ""))
	snapshot.is_focus_character = bool(character["is_focus_character"])
	return snapshot


func _make_organization_summary(organization: Dictionary, character_by_id: Dictionary, location_by_id: Dictionary) -> RefCounted:
	var snapshot := ORGANIZATION_SUMMARY_SCRIPT.new()
	snapshot.runtime_id = int(organization["runtime_id"])
	snapshot.definition_id = StringName(organization["definition_id"])
	snapshot.display_name = String(organization["display_name"])
	snapshot.manager_character_runtime_id = int(organization["manager_character_runtime_id"])
	var manager: Dictionary = character_by_id.get(snapshot.manager_character_runtime_id, {})
	snapshot.manager_display_name = String(manager.get("display_name", ""))
	snapshot.member_count = organization["member_character_runtime_ids"].size()
	snapshot.territory_count = organization["territory_cell_runtime_ids"].size()
	snapshot.base_location_runtime_id = int(organization["base_location_runtime_id"])
	var base: Dictionary = location_by_id.get(snapshot.base_location_runtime_id, {})
	snapshot.base_location_display_name = String(base.get("display_name", ""))
	snapshot.position_count = organization.get("position_appointments", []).size()
	var organization_state: Variant = _world_state.organizations.get_organization(snapshot.runtime_id)
	snapshot.readable_report_count = _organization_authority.get_readable_reports(
		organization_state, snapshot.manager_character_runtime_id, _world_state.absolute_sim_tick
	).size()
	for issue: Dictionary in organization.get("issues", []):
		if String(issue.get("status", "")) in ["new", "in_progress", "deferred"]:
			snapshot.active_issue_count += 1
	for decision: Dictionary in organization.get("decisions", []):
		if String(decision.get("status", "")) in ["draft", "approved", "active"]:
			snapshot.open_decision_count += 1
	for reservation: Dictionary in organization.get("reservations", []):
		if String(reservation.get("status", "")) in ["proposed", "active"]:
			snapshot.blocking_reservation_count += 1
	for task: Dictionary in organization.get("tasks", []):
		if String(task.get("status", "")) in ["draft", "published", "delivered", "responding", "in_progress"]:
			snapshot.open_task_count += 1
	return snapshot


func _string_name_array_to_strings(values: Array[StringName]) -> Array[String]:
	var result: Array[String] = []
	for value: StringName in values:
		result.append(String(value))
	return result


func _definition_display_names(file_id: StringName, id_field: String) -> Dictionary:
	var result: Dictionary = {}
	for row: Dictionary in _config_catalog.get_csv_rows(file_id):
		result[StringName(row[id_field])] = String(row["display_name"])
	return result


func _effective_personality(personality: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	var innate: Dictionary = personality["innate_base"]
	var persistent: Dictionary = personality["persistent_shaping"]
	var external: Dictionary = personality["external_influence"]
	for key: String in ["risk_taking", "ambition", "time_preference", "promise_keeping", "harm_attitude", "suspicion", "sociability"]:
		result[key] = clampi(int(innate[key]) + int(persistent[key]) + int(external[key]), 0, 100)
	return result


func _calculate_age(character: Dictionary) -> int:
	var date := _calendar_service.date_from_sim_tick(_world_state.absolute_sim_tick)
	if date == null:
		return 0
	var absolute_year_index: int = (date.jiazi_cycle - 1) * 60 + date.year_index
	var age: int = absolute_year_index - int(character["birth_year"])
	var birth_month: int = int(character["birth_month"])
	var birthday_reached := date.lunar_month > birth_month or (
		date.lunar_month == birth_month and (
			date.is_leap_month and not bool(character["birth_is_leap_month"])
			or date.is_leap_month == bool(character["birth_is_leap_month"]) and date.lunar_day >= int(character["birth_day"])
		)
	)
	return maxi(0, age if birthday_reached else age - 1)


func _calendar_display(sim_tick: int) -> String:
	if sim_tick < 0:
		return "无"
	var date := _calendar_service.date_from_sim_tick(sim_tick)
	return "未知" if date == null else date.format_display()


func _format_event(event: DomainEvent) -> String:
	match event.event_type:
		&"world_initialized":
			return "[事件#%d] 世界已初始化：种子%d，数据版本%s。" % [event.event_id, event.structured_payload.get("world_seed", 0), event.structured_payload.get("data_version", "-")]
		&"world_bootstrapped":
			return "[事件#%d] 场景%s建局完成：%d格、%d地点、%d路线、%d人物、%d宗门。" % [
				event.event_id,
				event.structured_payload.get("scenario_definition_id", "-"),
				event.structured_payload.get("cell_count", 0),
				event.structured_payload.get("location_count", 0),
				event.structured_payload.get("route_count", 0),
				event.structured_payload.get("character_count", 0),
				event.structured_payload.get("organization_count", 0),
			]
		&"month_started":
			return "[事件#%d] 月份#%d开始，目标月界SimTick %d。" % [
				event.event_id,
				event.structured_payload.get("month_index", 0),
				event.structured_payload.get("next_month_sim_tick", 0),
			]
		&"simulation_phase_started":
			return "[事件#%d] 月份#%d阶段%d（%s）开始。" % [
				event.event_id,
				event.structured_payload.get("month_index", 0),
				event.structured_payload.get("phase_index", 0),
				event.structured_payload.get("phase_id", "-"),
			]
		&"simulation_phase_completed":
			return "[事件#%d] 月份#%d阶段%d（%s）完成。" % [
				event.event_id,
				event.structured_payload.get("month_index", 0),
				event.structured_payload.get("phase_index", 0),
				event.structured_payload.get("phase_id", "-"),
			]
		&"simulation_phase_failed":
			return "[事件#%d] 月份#%d阶段%d（%s）失败：%s。" % [
				event.event_id,
				event.structured_payload.get("month_index", 0),
				event.structured_payload.get("phase_index", 0),
				event.structured_payload.get("phase_id", "-"),
				event.result_code,
			]
		&"character_planning_batch_evaluated":
			return "[事件#%d] 月份#%d完成人物议题与规划深度评估：%d人。" % [
				event.event_id,
				event.structured_payload.get("month_index", 0),
				event.structured_payload.get("character_count", 0),
			]
		&"character_jobs_batch_updated":
			return "[事件#%d] 月份#%d完成 Job 调度：%s。" % [
				event.event_id,
				event.structured_payload.get("month_index", 0),
				JSON.stringify(event.structured_payload.get("counts", {})),
			]
		&"character_movement_repair_failed":
			return "[事件#%d] 月份#%d人物移动中断（目标地点#%d 不可达）：%s。" % [
				event.event_id,
				event.structured_payload.get("month_index", 0),
				event.structured_payload.get("target_location_runtime_id", 0),
				event.result_code,
			]
		&"wilderness_challenge_resolved":
			return "[事件#%d] 人物完成野外挑战%s：%s。" % [
				event.event_id,
				event.structured_payload.get("challenge_definition_id", "-"),
				event.result_code,
			]
		&"organization_issue_created":
			return "[事件#%d] 宗门#%d登记议题#%d。" % [event.event_id, event.structured_payload.get("organization_runtime_id", 0), event.structured_payload.get("issue_runtime_id", 0)]
		&"organization_decision_drafted":
			return "[事件#%d] 宗门#%d形成决议草案#%d，等待管理工作完成。" % [event.event_id, event.structured_payload.get("organization_runtime_id", 0), event.structured_payload.get("decision_runtime_id", 0)]
		&"organization_decision_activated":
			return "[事件#%d] 宗门决议#%d已批准并激活。" % [event.event_id, event.structured_payload.get("decision_runtime_id", 0)]
		&"organization_task_published":
			return "[事件#%d] 宗门#%d发布并送达任务#%d，候选%s。" % [
				event.event_id,
				event.structured_payload.get("organization_runtime_id", 0),
				event.structured_payload.get("task_runtime_id", 0),
				JSON.stringify(event.structured_payload.get("delivered_character_runtime_ids", [])),
			]
		&"organization_task_response_recorded":
			return "[事件#%d] 人物#%d接受宗门任务#%d。" % [event.event_id, event.structured_payload.get("character_runtime_id", 0), event.structured_payload.get("task_runtime_id", 0)]
		&"organization_task_stance_selected":
			return "[事件#%d] 人物#%d对任务#%d选择尽力执行立场。" % [event.event_id, event.structured_payload.get("character_runtime_id", 0), event.structured_payload.get("task_runtime_id", 0)]
		&"organization_task_item_picked_up":
			return "[事件#%d] 人物#%d在任务#%d中完成物品领取。" % [event.event_id, event.structured_payload.get("character_runtime_id", 0), event.structured_payload.get("task_runtime_id", 0)]
		&"organization_task_completed":
			return "[事件#%d] 人物#%d完成宗门任务#%d交付。" % [event.event_id, event.structured_payload.get("character_runtime_id", 0), event.structured_payload.get("task_runtime_id", 0)]
		&"organization_task_evaluated":
			return "[事件#%d] 宗门任务#%d已完成结果与责任评价并记账。" % [event.event_id, event.structured_payload.get("task_runtime_id", 0)]
		&"territory_production_settled":
			return "[事件#%d] 宗门#%d完成领地产出结算：仙稻%d、仙气%d。" % [event.event_id, event.structured_payload.get("organization_runtime_id", 0), event.structured_payload.get("immortal_rice_units", 0), event.structured_payload.get("immortal_qi_units", 0)]
		&"territory_claimed":
			return "[事件#%d] 宗门任务#%d完成阵基交付并建立新领地。" % [event.event_id, event.structured_payload.get("task_runtime_id", 0)]
		&"newcomer_entered_world":
			return "[事件#%d] 胎息新人#%d进入世界，道途%s，年龄%d岁。" % [event.event_id, event.structured_payload.get("character_runtime_id", 0), event.structured_payload.get("path_definition_id", "-"), event.structured_payload.get("age_years", 0)]
		&"newcomer_joined_organization":
			return "[事件#%d] 新人#%d经管理审查加入宗门#%d。" % [event.event_id, event.structured_payload.get("character_runtime_id", 0), event.structured_payload.get("organization_runtime_id", 0)]
		&"technique_inheritance_assigned":
			return "[事件#%d] 新人#%d获分配实体书#%d中的卷章%s。" % [event.event_id, event.structured_payload.get("character_runtime_id", 0), event.structured_payload.get("item_runtime_id", 0), event.structured_payload.get("chapter_id", "-")]
		&"recruitment_batch_completed":
			return "[事件#%d] 第%d年五年补员完成：人口档%s，新人%s。" % [event.event_id, event.structured_payload.get("absolute_year", 0), event.structured_payload.get("population_band", "-"), JSON.stringify(event.structured_payload.get("created_character_runtime_ids", []))]
		&"month_completed":
			return "[事件#%d] 月份#%d完成，到达SimTick %d。" % [
				event.event_id,
				event.structured_payload.get("completed_month_index", 0),
				event.structured_payload.get("reached_sim_tick", 0),
			]
		&"simulation_paused_at_month_end":
			return "[事件#%d] 已在月份#%d月初边界暂停。" % [
				event.event_id,
				event.structured_payload.get("next_month_index", 0),
			]
		&"orchestration_error":
			return "[事件#%d] 月份#%d编排错误：%s。" % [
				event.event_id,
				event.structured_payload.get("month_index", 0),
				event.result_code,
			]
		&"time_advanced":
			return "[事件#%d] 时间从SimTick %d推进至%d。" % [event.event_id, event.structured_payload.get("from_tick", 0), event.structured_payload.get("to_tick", 0)]
		&"command_rejected":
			return "[事件#%d] 命令#%d被拒绝：%s。" % [event.event_id, event.source_command_id, event.result_code]
		_:
			return "[事件#%d] %s：%s。" % [event.event_id, event.event_type, event.result_code]


func _issue_type_display(issue_type_id: StringName) -> String:
	match issue_type_id:
		&"issue_no_valid_plan": return "缺少有效行动计划"
		&"issue_cultivation_development": return "修行发展"
		&"issue_life_review_due": return "人生主轴审视到期"
		&"issue_injury_recovery": return "伤势恢复"
		&"issue_resource_bottleneck": return "资源瓶颈"
		&"issue_wilderness_challenge": return "已知野外挑战机会"
		&"issue_job_feedback": return "行动反馈"
		&"issue_information_gap": return "信息情报缺口"
		&"issue_social_bond": return "社交联结"
		&"issue_social_maintenance": return "社交维系"
	return String(issue_type_id)


func _bottleneck_display(bottleneck_id: StringName) -> String:
	match bottleneck_id:
		&"bottleneck_cultivation_progress": return "修为积累不足"
		&"bottleneck_junior_development": return "后辈成长条件不足"
		&"bottleneck_organization_capacity": return "宗门发展能力不足"
		&"bottleneck_unknown_world": return "对外界了解不足"
		&"bottleneck_stability_risk": return "生活稳定性存在风险"
		&"bottleneck_knowledge_gap": return "知识与见闻存在缺口"
		&"bottleneck_information_gap": return "信息与情报覆盖不足"
		&"bottleneck_social_connection": return "人际关系网络稀疏"
	return String(bottleneck_id)
