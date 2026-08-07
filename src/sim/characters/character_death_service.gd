class_name CharacterDeathService
extends RefCounted

const TRACE_SCRIPT := preload("res://src/sim/state/world/perceptible_trace_state.gd")


func settle_death(world_state: WorldState, character_runtime_id: int, cause_code: StringName, source_event_id: int = 0, murderer_runtime_id: int = 0) -> Dictionary:
	var character: Variant = world_state.characters.get_character(character_runtime_id)
	if character == null:
		return {"changed": false, "errors": ["死亡结算引用未知人物。"], "event_specs": [] as Array[Dictionary]}
	if character.life_state == &"dead":
		return {"changed": false, "errors": [] as Array[String], "event_specs": [] as Array[Dictionary]}
	character.life_state = &"dead"
	character.died_sim_tick = world_state.absolute_sim_tick
	character.death_cause_code = cause_code
	character.death_source_event_id = source_event_id
	character.murdered_by_runtime_id = murderer_runtime_id
	character.vital_state.health = 0
	character.vital_state.injury_severity = 100
	character.vital_state.state_version += 1
	# 复仇种子：死者宗门同门对凶手产生仇恨
	if murderer_runtime_id > 0:
		_establish_hatred(world_state, character, murderer_runtime_id)
	var decision: Variant = character.decision_state
	for job: Variant in decision.jobs:
		if job.status in [&"scheduled", &"running"]:
			_release_job_item(world_state, job)
			job.status = &"cancelled"
			job.result_code = &"owner_died"
			job.revision += 1
	decision.foreground_job_runtime_id = 0
	for commitment: Variant in decision.commitments:
		if commitment.status == &"active":
			commitment.status = &"released"
			commitment.revision += 1
	for commitment: Variant in decision.organization_task_commitments:
		if commitment.status == &"active":
			commitment.status = &"cancelled"
			commitment.last_result_code = &"participant_died"
			commitment.revision += 1
	decision.decision_state_version += 1
	var organization: Variant = world_state.organizations.get_organization(character.organization_runtime_id)
	if organization != null:
		organization.resources["immortal_rice_units"] = int(organization.resources.get("immortal_rice_units", 0)) + character.cultivation_state.immortal_rice_units
		organization.resources["immortal_qi_units"] = int(organization.resources.get("immortal_qi_units", 0)) + character.cultivation_state.immortal_qi_units
		character.cultivation_state.immortal_rice_units = 0
		character.cultivation_state.immortal_qi_units = 0
		for appointment: RefCounted in organization.position_appointments:
			if appointment.holder_character_runtime_id == character.runtime_id and appointment.status == &"active":
				appointment.status = &"ended"
				appointment.ended_sim_tick = maxi(1, world_state.absolute_sim_tick)
				appointment.revision += 1
		for reservation: RefCounted in organization.reservations:
			if reservation.subject_kind == &"character" and reservation.subject_runtime_id == character.runtime_id and reservation.is_blocking():
				reservation.status = &"released"
				reservation.ended_sim_tick = world_state.absolute_sim_tick
				reservation.last_result_code = &"reserved_character_died"
				reservation.revision += 1
	var dropped_item_ids: Array[int] = world_state.items.drop_owned_items(character.runtime_id, character.location_runtime_id)
	character.estate_settled = true
	character.cultivation_state.state_version += 1
	_leave_death_omen(world_state, character)
	return {
		"changed": true,
		"dropped_item_runtime_ids": dropped_item_ids,
		"errors": [] as Array[String],
		"event_specs": [{
			"actor_ids": [character.runtime_id],
			"event_type": &"character_died",
			"payload": {"cause_code": String(cause_code), "character_runtime_id": character.runtime_id, "dropped_item_runtime_ids": dropped_item_ids},
			"priority": 30,
			"result_code": cause_code,
			"target_ids": [character.runtime_id] + dropped_item_ids,
		}],
	}


# 批次5 / 5E：修行者陨落异象——死亡地点产生局部异象信号（可调查），同地修行者感知为 omen InfoItem。
func _leave_death_omen(world_state: WorldState, deceased: Variant) -> void:
	if world_state == null or world_state.traces == null or deceased == null or deceased.location_runtime_id <= 0:
		return
	var trace: Variant = TRACE_SCRIPT.new()
	trace.runtime_id = world_state.allocate_runtime_id()
	trace.trace_kind = &"death_omen"
	trace.location_runtime_id = int(deceased.location_runtime_id)
	trace.carrier_kind = &"location"
	trace.carrier_runtime_id = int(deceased.location_runtime_id)
	trace.signature = &"death"
	trace.strength = 8
	trace.created_sim_tick = world_state.absolute_sim_tick
	trace.expires_sim_tick = world_state.absolute_sim_tick + 6 * 30 * 1440
	trace.summary = "此地有修行者陨落异象"
	world_state.traces.add(trace)
	for character_runtime_id: int in world_state.characters.get_runtime_ids():
		var observer: Variant = world_state.characters.get_character(character_runtime_id)
		if observer == null or observer.life_state != &"alive" or observer.runtime_id == deceased.runtime_id:
			continue
		if observer.location_runtime_id != deceased.location_runtime_id:
			continue
		if observer.decision_state == null or observer.decision_state.cognition == null:
			continue
		observer.decision_state.cognition.add_info_item(
			observer.runtime_id, &"omen", int(deceased.runtime_id), 0, &"death_omen", &"medium", &"vague",
			"附近有修行者陨落", &"death_omen", world_state.absolute_sim_tick, world_state.allocate_runtime_id())


func _establish_hatred(world_state: WorldState, deceased: Variant, murderer_runtime_id: int) -> void:
	if world_state == null or world_state.hatred_entries == null:
		return
	var members: Array[int] = []
	if deceased.organization_runtime_id > 0:
		var organization: Variant = world_state.organizations.get_organization(deceased.organization_runtime_id)
		if organization != null:
			members = organization.member_character_runtime_ids.duplicate()
	else:
		for character_runtime_id: int in world_state.characters.get_runtime_ids():
			var other: Variant = world_state.characters.get_character(character_runtime_id)
			if other != null and other.life_state == &"alive" and other.location_runtime_id == deceased.location_runtime_id:
				members.append(character_runtime_id)
	for member_id: int in members:
		if member_id == murderer_runtime_id or member_id == deceased.runtime_id:
			continue
		var member: Variant = world_state.characters.get_character(member_id)
		if member == null or member.life_state != &"alive":
			continue
		if not member.decision_state.cognition.known_character_runtime_ids.has(murderer_runtime_id):
			continue
		world_state.hatred_entries.append({
			"hater_runtime_id": member_id,
			"target_runtime_id": murderer_runtime_id,
			"established_sim_tick": world_state.absolute_sim_tick,
			"reason": "vengeance_for_" + str(deceased.runtime_id),
		})


func _release_job_item(world_state: WorldState, job: Variant) -> void:
	if job.target_item_runtime_id <= 0:
		return
	var item: Variant = world_state.items.get_item(job.target_item_runtime_id)
	if item != null and item.reserved_job_runtime_id == job.runtime_id:
		item.reserved_job_runtime_id = 0
