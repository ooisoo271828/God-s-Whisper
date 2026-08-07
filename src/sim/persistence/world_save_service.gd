class_name WorldSaveService
extends RefCounted

const FORMAT_ID: String = "gods-whisper-world-save"
const SAVE_SCHEMA_VERSION: int = 5

const SPATIAL_GRID_SCRIPT := preload("res://src/sim/state/map/spatial_grid_service.gd")
const CELL_SCRIPT := preload("res://src/sim/state/map/map_cell_state.gd")
const LOCATION_SCRIPT := preload("res://src/sim/state/map/location_state.gd")
const ROUTE_SCRIPT := preload("res://src/sim/state/map/route_state.gd")
const ORGANIZATION_SCRIPT := preload("res://src/sim/state/organizations/organization_state.gd")
const ORGANIZATION_APPOINTMENT_SCRIPT := preload("res://src/sim/state/organizations/organization_position_appointment_state.gd")
const ORGANIZATION_REPORT_SCRIPT := preload("res://src/sim/state/organizations/organization_report_state.gd")
const ORGANIZATION_ISSUE_SCRIPT := preload("res://src/sim/state/organizations/organization_issue_state.gd")
const ORGANIZATION_DECISION_SCRIPT := preload("res://src/sim/state/organizations/organization_decision_state.gd")
const ORGANIZATION_RESERVATION_SCRIPT := preload("res://src/sim/state/organizations/organization_reservation_state.gd")
const ORGANIZATION_TASK_SCRIPT := preload("res://src/sim/state/organizations/organization_task_state.gd")
const ORGANIZATION_TASK_SLOT_SCRIPT := preload("res://src/sim/state/organizations/organization_task_participant_slot_state.gd")
const ORGANIZATION_SHOP_LISTING_SCRIPT := preload("res://src/sim/state/organizations/organization_shop_listing_state.gd")
const ORGANIZATION_AUTHORITY_SCRIPT := preload("res://src/sim/organizations/organization_authority_service.gd")
const ORGANIZATION_DECISION_SERVICE_SCRIPT := preload("res://src/sim/organizations/organization_decision_service.gd")
const ORGANIZATION_TASK_SERVICE_SCRIPT := preload("res://src/sim/organizations/organization_task_service.gd")
const CHARACTER_SCRIPT := preload("res://src/sim/state/characters/character_state.gd")
const DECISION_SCRIPT := preload("res://src/sim/state/characters/character_decision_state.gd")
const GOAL_SCRIPT := preload("res://src/sim/state/characters/long_term_goal_state.gd")
const RELATIONSHIP_SCRIPT := preload("res://src/sim/state/characters/character_relationship_state.gd")
const INFO_ITEM_SCRIPT := preload("res://src/sim/state/characters/character_info_item_state.gd")
const BOTTLENECK_SCRIPT := preload("res://src/sim/state/characters/character_bottleneck_state.gd")
const STRATEGY_SCRIPT := preload("res://src/sim/state/characters/character_strategy_state.gd")
const PLAN_STEP_SCRIPT := preload("res://src/sim/state/characters/character_plan_step_state.gd")
const COMMITMENT_SCRIPT := preload("res://src/sim/state/characters/character_commitment_state.gd")
const ORGANIZATION_TASK_COMMITMENT_SCRIPT := preload("res://src/sim/state/characters/character_organization_task_commitment_state.gd")
const JOB_SCRIPT := preload("res://src/sim/state/characters/character_job_state.gd")
const ISSUE_SCRIPT := preload("res://src/sim/state/characters/character_issue_state.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const DC := preload("res://src/sim/divine/divine_command.gd")
const TRACE_SCRIPT := preload("res://src/sim/state/world/perceptible_trace_state.gd")

var _hash_service := StateHashService.new()


func save_to_file(path: String, world_state: WorldState, catalog: ConfigCatalog) -> Array[String]:
	var errors: Array[String] = []
	if path.is_empty() or world_state == null or catalog == null:
		return ["存档路径、世界状态和配置目录不得为空。"]
	var envelope: Dictionary = create_envelope(world_state, catalog)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ["无法写入存档：%s。" % path]
	file.store_var(envelope, false)
	if file.get_error() != OK:
		errors.append("写入存档失败：%s。" % path)
	return errors


func load_from_file(path: String, catalog: ConfigCatalog) -> Dictionary:
	if path.is_empty() or catalog == null:
		return {"errors": ["读档路径和配置目录不得为空。"], "world_state": null}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"errors": ["无法读取存档：%s。" % path], "world_state": null}
	var envelope: Variant = file.get_var(false)
	if file.get_error() != OK and file.get_error() != ERR_FILE_EOF:
		return {"errors": ["存档二进制载荷损坏：%s。" % path], "world_state": null}
	return restore_from_envelope(envelope, catalog)


func create_envelope(world_state: WorldState, catalog: ConfigCatalog) -> Dictionary:
	var payload: Dictionary = _hash_service.build_canonical_state(world_state, catalog)
	var saved_state_hash := CanonicalJsonSerializer.sha256(payload)
	payload["random_full"] = world_state.random_streams.get_state_snapshot()
	return {
		"data_manifest_hash": catalog.manifest_hash,
		"data_version": catalog.data_version,
		"format_id": FORMAT_ID,
		"payload": payload,
		"payload_hash": _binary_payload_hash(payload),
		"project_version": String(ProjectSettings.get_setting("application/config/version", "")),
		"rules_version": ConfigService.CURRENT_RULES_VERSION,
		"save_schema_version": SAVE_SCHEMA_VERSION,
		"saved_state_hash": saved_state_hash,
		"state_hash_schema_version": StateHashService.STATE_HASH_SCHEMA_VERSION,
	}


func restore_from_envelope(raw_envelope: Variant, catalog: ConfigCatalog) -> Dictionary:
	var errors: Array[String] = []
	if not raw_envelope is Dictionary:
		return {"errors": ["存档根对象必须是字典。"], "world_state": null}
	var envelope: Dictionary = raw_envelope
	_validate_envelope(envelope, catalog, errors)
	if not errors.is_empty():
		return {"errors": errors, "world_state": null}
	var payload: Dictionary = envelope["payload"]
	var world := _restore_world(payload, errors)
	if world == null or not errors.is_empty():
		return {"errors": errors, "world_state": null}
	_validate_restored_world(world, catalog, errors)
	var actual_hash := _hash_service.calculate(world, catalog)
	if actual_hash != String(envelope["saved_state_hash"]):
		errors.append("读档后状态哈希不匹配。期望=%s 实际=%s。" % [envelope["saved_state_hash"], actual_hash])
	return {"errors": errors, "world_state": world if errors.is_empty() else null}


func _validate_envelope(envelope: Dictionary, catalog: ConfigCatalog, errors: Array[String]) -> void:
	for key: String in ["format_id", "save_schema_version", "rules_version", "data_version", "data_manifest_hash", "state_hash_schema_version", "payload_hash", "saved_state_hash", "payload"]:
		if not envelope.has(key):
			errors.append("存档缺少字段：%s。" % key)
	if not errors.is_empty():
		return
	if String(envelope["format_id"]) != FORMAT_ID:
		errors.append("存档格式标识不兼容。")
	if int(envelope["save_schema_version"]) != SAVE_SCHEMA_VERSION:
		errors.append("存档schema版本不兼容：%s。" % envelope["save_schema_version"])
	if String(envelope["rules_version"]) != ConfigService.CURRENT_RULES_VERSION:
		errors.append("存档规则版本不兼容。")
	if String(envelope["data_version"]) != catalog.data_version or String(envelope["data_manifest_hash"]) != catalog.manifest_hash:
		errors.append("存档数据版本或清单哈希与当前配置不一致。")
	if String(envelope["state_hash_schema_version"]) != StateHashService.STATE_HASH_SCHEMA_VERSION:
		errors.append("存档状态哈希schema不兼容。")
	if not envelope["payload"] is Dictionary:
		errors.append("存档payload必须是字典。")
	elif _binary_payload_hash(envelope["payload"]) != String(envelope["payload_hash"]):
		errors.append("存档payload完整性校验失败。")


func _binary_payload_hash(payload: Dictionary) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(var_to_bytes(payload))
	return context.finish().hex_encode()


func _restore_world(payload: Dictionary, errors: Array[String]) -> WorldState:
	for key: String in ["world_seed", "sim_tick", "next_runtime_id", "creation_sequence", "time_state_version", "scenario_definition_id", "last_recruitment_batch_absolute_year", "recruitment_batch_count", "map", "characters", "organizations", "items", "trade_offers", "flow", "events", "pending_events", "random_full", "pending_divine_commands"]:		if not payload.has(key):
			errors.append("存档payload缺少字段：%s。" % key)
	if not errors.is_empty():
		return null
	var world := WorldState.new()
	world.initialize(int(payload["world_seed"]))
	if not world.sim_clock.advance_by(int(payload["sim_tick"])):
		errors.append("存档模拟时刻无效。")
	if not world.runtime_id_allocator.restore_next_runtime_id(int(payload["next_runtime_id"])):
		errors.append("存档下一运行ID无效。")
	world.creation_sequence = int(payload["creation_sequence"])
	world.time_state_version = int(payload["time_state_version"])
	world.scenario_definition_id = StringName(payload["scenario_definition_id"])
	world.last_recruitment_batch_absolute_year = int(payload["last_recruitment_batch_absolute_year"])
	world.recruitment_batch_count = int(payload["recruitment_batch_count"])
	var random_errors: Array[String] = world.random_streams.restore_state(payload["random_full"])
	errors.append_array(random_errors)
	_restore_map(world, payload["map"], errors)
	_restore_characters(world, payload["characters"], errors)
	_restore_organizations(world, payload["organizations"], errors)
	_restore_items(world, payload["items"], errors)
	world.trade_offers.assign(payload["trade_offers"])
	_restore_rumor_fields(world, payload.get("rumor_fields", []), errors)
	_restore_traces(world, payload.get("traces", []), errors)
	if world.combat_service != null:
		world.combat_service.restore_from_canonical_array(payload.get("combat", []), world)
	world.hatred_entries.assign(payload.get("hatred_entries", []))
	world.pending_divine_commands = _restore_divine_commands(payload.get("pending_divine_commands", []))
	_restore_flow(world, payload["flow"])
	_restore_events(world, payload["events"], payload["pending_events"], errors)
	return world


func _restore_map(world: WorldState, data: Dictionary, errors: Array[String]) -> void:
	world.map_state.width = int(data.get("width", 0))
	world.map_state.height = int(data.get("height", 0))
	for raw: Dictionary in data.get("cells", []):
		var cell := CELL_SCRIPT.new()
		_assign(cell, raw, ["location_runtime_ids"])
		if not world.map_state.add_cell(cell): errors.append("读档重建格子失败：%s。" % raw.get("runtime_id", 0))
	for raw: Dictionary in data.get("locations", []):
		var location := LOCATION_SCRIPT.new()
		_assign(location, raw, ["route_runtime_ids"])
		if not world.map_state.add_location(location): errors.append("读档重建地点失败：%s。" % raw.get("runtime_id", 0))
	for raw: Dictionary in data.get("routes", []):
		var route := ROUTE_SCRIPT.new()
		_assign(route, raw)
		if not world.map_state.add_route(route): errors.append("读档重建路线失败：%s。" % raw.get("runtime_id", 0))
	# 6B.3：派生索引与路径缓存不入档，读档后统一重建/清空，杜绝跨档串味。
	world.map_state.rebuild_spatial_index()
	SPATIAL_GRID_SCRIPT.clear_path_cache()


func _restore_characters(world: WorldState, values: Array, errors: Array[String]) -> void:
	for raw: Dictionary in values:
		var character := CHARACTER_SCRIPT.new()
		_assign(character, raw, ["decision_state", "vital_state", "cultivation_state", "livelihood_state", "knowledge_state", "combat_state"])
		character.decision_state = _restore_decision(raw.get("decision_state", {}))
		_assign(character.vital_state, raw.get("vital_state", {}))
		_assign(character.cultivation_state, raw.get("cultivation_state", {}))
		_assign(character.livelihood_state, raw.get("livelihood_state", {}))
		_restore_knowledge(character.knowledge_state, raw.get("knowledge_state", {}))
		_restore_combat(character.combat_state, raw.get("combat_state", {}))
		if not world.characters.add(character): errors.append("读档重建人物失败：%s。" % raw.get("runtime_id", 0))


func _restore_combat(combat: Variant, data: Dictionary) -> void:
	if combat == null or data.is_empty():
		return
	combat.unlocked_skill_ids.assign(data.get("unlocked_skill_ids", []))
	combat.equipped_skill_ids.assign(data.get("equipped_skill_ids", []))
	combat.skill_slot_limit = int(data.get("skill_slot_limit", 2))
	combat.version = int(data.get("version", 0))


func _restore_knowledge(knowledge: Variant, data: Dictionary) -> void:
	if knowledge == null or data.is_empty():
		return
	for entry: Dictionary in data.get("entries", []):
		knowledge.gain_knowledge(
			StringName(entry.get("kind", "")), StringName(entry.get("object_id", "")),
			int(entry.get("level", 1)), StringName(entry.get("source", "")), int(entry.get("updated_sim_tick", 0))
		)


func _restore_decision(data: Dictionary) -> Variant:
	var decision := DECISION_SCRIPT.new()
	var nested := ["personality", "cognition", "relationships", "long_term_goals", "bottlenecks", "strategies", "rolling_plan_steps", "commitments", "organization_task_commitments", "jobs", "issues"]
	_assign(decision, data, nested)
	var personality: Dictionary = data.get("personality", {})
	decision.personality.innate_base.set_from_dict(personality.get("innate_base", {}))
	decision.personality.persistent_shaping.set_from_dict(personality.get("persistent_shaping", {}))
	decision.personality.external_influence.set_from_dict(personality.get("external_influence", {}))
	_assign(decision.cognition, data.get("cognition", {}), ["info_items"])
	decision.cognition.info_items.assign(_restore_object_array(data.get("cognition", {}).get("info_items", []), INFO_ITEM_SCRIPT))
	decision.relationships = _restore_object_array(data.get("relationships", []), RELATIONSHIP_SCRIPT)
	decision.long_term_goals = _restore_object_array(data.get("long_term_goals", []), GOAL_SCRIPT)
	decision.bottlenecks = _restore_object_array(data.get("bottlenecks", []), BOTTLENECK_SCRIPT)
	decision.strategies = _restore_object_array(data.get("strategies", []), STRATEGY_SCRIPT)
	decision.rolling_plan_steps = _restore_object_array(data.get("rolling_plan_steps", []), PLAN_STEP_SCRIPT)
	decision.commitments = _restore_object_array(data.get("commitments", []), COMMITMENT_SCRIPT)
	decision.organization_task_commitments = _restore_object_array(data.get("organization_task_commitments", []), ORGANIZATION_TASK_COMMITMENT_SCRIPT)
	decision.jobs = _restore_object_array(data.get("jobs", []), JOB_SCRIPT)
	decision.issues = _restore_object_array(data.get("issues", []), ISSUE_SCRIPT)
	return decision


func _restore_object_array(values: Array, script: Script) -> Array:
	var result: Array = []
	for raw: Dictionary in values:
		var object: Variant = script.new()
		_assign(object, raw)
		result.append(object)
	return result


func _restore_organizations(world: WorldState, values: Array, errors: Array[String]) -> void:
	for raw: Dictionary in values:
		var organization := ORGANIZATION_SCRIPT.new()
		_assign(organization, raw, ["position_appointments", "reports", "issues", "decisions", "reservations", "tasks", "task_participant_slots", "shop_listings"])
		for appointment_raw: Dictionary in raw.get("position_appointments", []):
			var appointment := ORGANIZATION_APPOINTMENT_SCRIPT.new()
			_assign(appointment, appointment_raw)
			organization.position_appointments.append(appointment)
		for report_raw: Dictionary in raw.get("reports", []):
			var report := ORGANIZATION_REPORT_SCRIPT.new()
			_assign(report, report_raw)
			organization.reports.append(report)
		for issue_raw: Dictionary in raw.get("issues", []):
			var issue := ORGANIZATION_ISSUE_SCRIPT.new()
			_assign(issue, issue_raw, ["source_report_runtime_ids", "eligible_candidates", "rejected_candidates"])
			issue.source_report_runtime_ids.assign(issue_raw.get("source_report_runtime_ids", []))
			issue.eligible_candidates.assign(issue_raw.get("eligible_candidates", []))
			issue.rejected_candidates.assign(issue_raw.get("rejected_candidates", []))
			organization.issues.append(issue)
		for decision_raw: Dictionary in raw.get("decisions", []):
			var decision := ORGANIZATION_DECISION_SCRIPT.new()
			_assign(decision, decision_raw, ["permission_basis_ids", "reservation_runtime_ids", "cause_event_ids"])
			decision.permission_basis_ids.assign(decision_raw.get("permission_basis_ids", []))
			decision.reservation_runtime_ids.assign(decision_raw.get("reservation_runtime_ids", []))
			decision.cause_event_ids.assign(decision_raw.get("cause_event_ids", []))
			organization.decisions.append(decision)
		for reservation_raw: Dictionary in raw.get("reservations", []):
			var reservation := ORGANIZATION_RESERVATION_SCRIPT.new()
			_assign(reservation, reservation_raw)
			organization.reservations.append(reservation)
		for task_raw: Dictionary in raw.get("tasks", []):
			var task := ORGANIZATION_TASK_SCRIPT.new()
			_assign(task, task_raw, ["permission_basis_ids", "authorized_reservation_runtime_ids", "participant_slot_runtime_ids", "account_entry_runtime_ids"])
			task.permission_basis_ids.assign(task_raw.get("permission_basis_ids", []))
			task.authorized_reservation_runtime_ids.assign(task_raw.get("authorized_reservation_runtime_ids", []))
			task.participant_slot_runtime_ids.assign(task_raw.get("participant_slot_runtime_ids", []))
			task.account_entry_runtime_ids.assign(task_raw.get("account_entry_runtime_ids", []))
			organization.tasks.append(task)
		for slot_raw: Dictionary in raw.get("task_participant_slots", []):
			var slot := ORGANIZATION_TASK_SLOT_SCRIPT.new()
			_assign(slot, slot_raw, ["eligible_character_runtime_ids", "delivered_character_runtime_ids"])
			slot.eligible_character_runtime_ids.assign(slot_raw.get("eligible_character_runtime_ids", []))
			slot.delivered_character_runtime_ids.assign(slot_raw.get("delivered_character_runtime_ids", []))
			organization.task_participant_slots.append(slot)
		for listing_raw: Dictionary in raw.get("shop_listings", []):
			var listing := ORGANIZATION_SHOP_LISTING_SCRIPT.new()
			_assign(listing, listing_raw)
			organization.shop_listings.append(listing)
		if not world.organizations.add(organization): errors.append("读档重建宗门失败：%s。" % raw.get("runtime_id", 0))


func _restore_items(world: WorldState, values: Array, errors: Array[String]) -> void:
	for raw: Dictionary in values:
		var item := ITEM_SCRIPT.new()
		_assign(item, raw)
		if not world.items.add(item): errors.append("读档重建物品失败：%s。" % raw.get("runtime_id", 0))


func _restore_rumor_fields(world: WorldState, data: Array, errors: Array[String]) -> void:
	if not data is Array:
		return
	for raw: Dictionary in data:
		var location_id := int(raw.get("location_runtime_id", 0))
		if location_id <= 0:
			continue
		var field: Variant = world.rumor_fields.get_or_create_field(location_id)
		for rumor: Dictionary in raw.get("rumors", []):
			field.add_rumor(
				StringName(rumor.get("event_type", "")),
				int(rumor.get("actor_id", 0)), int(rumor.get("target_id", 0)), int(rumor.get("item_id", 0)),
				int(rumor.get("sim_tick", 0)), StringName(rumor.get("importance", "important")),
				String(rumor.get("summary", ""))
			)


func _restore_traces(world: WorldState, data: Array, errors: Array[String]) -> void:
	if not data is Array:
		return
	for raw: Dictionary in data:
		var trace := TRACE_SCRIPT.new()
		_assign(trace, raw)
		if not world.traces.add(trace):
			errors.append("读档重建感知点失败：%s。" % raw.get("runtime_id", 0))


func _restore_flow(world: WorldState, data: Dictionary) -> void:
	_assign(world.flow_state, data)


func _restore_divine_commands(raw: Array) -> Array[DC]:
	var result: Array[DC] = []
	for entry: Variant in raw:
		if not entry is Dictionary:
			continue
		result.append(DC.from_canonical_dict(entry))
	return result


func _restore_events(world: WorldState, events: Array, pending: Array, errors: Array[String]) -> void:
	world.event_store = DomainEventStore.new()
	world.event_queue = StableEventQueue.new()
	for raw: Dictionary in events:
		var event := _restore_event(raw)
		if not world.event_store.append(event): errors.append("读档重建领域事件失败：%s。" % raw.get("event_id", 0))
	for raw: Dictionary in pending:
		var event := _restore_event(raw)
		if not world.event_queue.schedule(event): errors.append("读档重建待处理事件失败：%s。" % raw.get("event_id", 0))


func _restore_event(data: Dictionary) -> DomainEvent:
	var event := DomainEvent.new()
	_assign(event, data, ["order_key"])
	var key_data: Dictionary = data.get("order_key", {})
	if not key_data.is_empty():
		event.order_key = StableOrderKey.new()
		_assign(event.order_key, key_data)
	return event


func _validate_restored_world(world: WorldState, catalog: ConfigCatalog, errors: Array[String]) -> void:
	errors.append_array(world.map_state.validate_invariants())
	errors.append_array(world.characters.validate_references(world.map_state, world.organizations, world.items))
	errors.append_array(world.organizations.validate_references(world.map_state, world.characters, world.items, world.event_store))
	var authority_service: RefCounted = ORGANIZATION_AUTHORITY_SCRIPT.new(catalog)
	errors.append_array(authority_service.get_errors())
	for organization_runtime_id: int in world.organizations.get_runtime_ids():
		errors.append_array(authority_service.validate_organization_positions(world.organizations.get_organization(organization_runtime_id)))
	var decision_service: RefCounted = ORGANIZATION_DECISION_SERVICE_SCRIPT.new(catalog)
	errors.append_array(decision_service.get_errors())
	var task_service: RefCounted = ORGANIZATION_TASK_SERVICE_SCRIPT.new(catalog)
	errors.append_array(task_service.get_errors())
	errors.append_array(world.items.validate(world))
	if String(catalog.data_version).is_empty() or String(catalog.manifest_hash).is_empty():
		errors.append("当前配置目录缺少版本或清单哈希。")


func _assign(object: Variant, data: Dictionary, excluded: Array = []) -> void:
	for raw_key: Variant in data.keys():
		var key := String(raw_key)
		if excluded.has(key) or not _has_property(object, key):
			continue
		var current: Variant = object.get(key)
		var value: Variant = data[raw_key]
		if current is Array and value is Array:
			current.assign(value)
		elif current is PackedInt64Array and value is Array:
			object.set(key, PackedInt64Array(value))
		elif current is Dictionary and value is Dictionary:
			object.set(key, value.duplicate(true))
		else:
			object.set(key, value)


func _has_property(object: Variant, property_name: String) -> bool:
	for descriptor: Dictionary in object.get_property_list():
		if String(descriptor["name"]) == property_name:
			return true
	return false
