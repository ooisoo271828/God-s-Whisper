class_name InteractionResolver
extends RefCounted

const TRADE_SCRIPT := preload("res://src/sim/economy/trade_service.gd")
const COMBAT_INITIATION_CHANCE: int = 0  # 0% - disabled by default, set >0 after M5 combat parameter tuning
const RUMOR_WINDOW_TICKS: int = 30 * 1440 * 2  # 2 个标准月内的新事件进入传播场

var _trades: RefCounted


func _init(catalog: ConfigCatalog = null) -> void:
	_trades = TRADE_SCRIPT.new(catalog)


func execute(world_state: WorldState) -> Array[String]:
	var errors: Array[String] = _trades.get_errors()
	if errors.is_empty():
		_trades.expire_due_offers(world_state)
	_attempt_combat_initiations(world_state)
	_propagate_rumors(world_state)
	_characters_hear_rumors(world_state)
	return errors


# 传播场：从事件库取出本Tick及之前的重要事件，注入对应地点传播场
func _propagate_rumors(world_state: WorldState) -> void:
	if world_state == null or world_state.rumor_fields == null:
		return
	world_state.rumor_fields.expire_all(world_state.absolute_sim_tick)
	var recent: Array = world_state.event_store.get_recent_events(64)
	for event: DomainEvent in recent:
		if int(event.world_tick) < world_state.absolute_sim_tick - RUMOR_WINDOW_TICKS:
			continue
		var payload: Dictionary = event.structured_payload
		var location_id := int(payload.get("location_runtime_id", 0))
		if location_id <= 0:
			location_id = int(payload.get("cell_runtime_id", 0))
			if location_id > 0:
				location_id = 0  # cell 不是 location，跳过
		if location_id <= 0:
			# 尝试从 actor 位置推导
			if not event.actor_ids.is_empty():
				var actor: Variant = world_state.characters.get_character(int(event.actor_ids[0]))
				if actor != null:
					location_id = actor.location_runtime_id
		if location_id <= 0:
			continue
		var importance: StringName = &"important"
		var field: Variant = world_state.rumor_fields.get_or_create_field(location_id)
		var actor_id: int = int(payload.get("character_runtime_id", 0)) if payload.has("character_runtime_id") else (int(event.actor_ids[0]) if not event.actor_ids.is_empty() else 0)
		field.add_rumor(
			event.event_type, actor_id,
			int(payload.get("target_runtime_id", 0)), int(payload.get("item_runtime_id", 0)),
			int(event.world_tick), importance, _rumor_summary(event)
		)


func _rumor_summary(event: DomainEvent) -> String:
	var payload: Dictionary = event.structured_payload
	return "%s: %s" % [String(event.result_code), JSON.stringify(payload).left(60)]


# 人物见闻：同地点人物听闻传播场中的近期事件
func _characters_hear_rumors(world_state: WorldState) -> void:
	if world_state == null or world_state.rumor_fields == null:
		return
	for character_runtime_id: int in world_state.characters.get_runtime_ids():
		var character: Variant = world_state.characters.get_character(character_runtime_id)
		if character == null or character.life_state != &"alive":
			continue
		var field: Variant = world_state.rumor_fields.get_field(character.location_runtime_id)
		if field == null:
			continue
		var rumors: Array[Dictionary] = field.get_recent_rumors(3)
		for rumor: Dictionary in rumors:
			character.decision_state.cognition.hear_rumor(rumor)


func _attempt_combat_initiations(world_state: WorldState) -> void:
	if world_state == null or world_state.combat_service == null:
		return
	var characters_by_location: Dictionary = {}
	for character_runtime_id: int in world_state.characters.get_runtime_ids():
		var character: Variant = world_state.characters.get_character(character_runtime_id)
		if character == null or character.life_state != &"alive":
			continue
		var loc_id: int = character.location_runtime_id
		if not characters_by_location.has(loc_id):
			characters_by_location[loc_id] = []
		(characters_by_location[loc_id] as Array).append(character)
	var personality_seed: int = world_state.draw_random_u32(&"personality")
	for loc_id: int in characters_by_location.keys():
		var chars: Array = characters_by_location[loc_id]
		if chars.size() < 2:
			continue
		# Sort by risk_taking descending - more aggressive characters act first
		chars.sort_custom(func(a: Variant, b: Variant) -> bool:
			var a_eff: Dictionary = a.decision_state.personality.get_effective_values()
			var b_eff: Dictionary = b.decision_state.personality.get_effective_values()
			return int(a_eff.get("risk_taking", 50)) > int(b_eff.get("risk_taking", 50))
		)
		for i in range(chars.size()):
			var attacker: Variant = chars[i]
			if attacker.decision_state.foreground_job_runtime_id > 0:
				continue  # Busy characters don't start fights
			for j in range(i + 1, chars.size()):
				var target: Variant = chars[j]
				if target.decision_state.foreground_job_runtime_id > 0:
					continue
				var eff: Dictionary = attacker.decision_state.personality.get_effective_values()
				var risk: int = int(eff.get("risk_taking", 50))
				var harm: int = int(eff.get("harm_attitude", 50))
				var chance: int = COMBAT_INITIATION_CHANCE * risk / 50
				if harm < 30:
					chance = chance * 2 / 3  # Less harmful characters less likely to attack
				var roll: int = world_state.draw_random_u32(&"combat_initiation") % 100
				if roll < chance:
					var combat_id: int = world_state.combat_service.initiate_combat(attacker.runtime_id, target.runtime_id, world_state)
					if combat_id > 0:
						world_state.event_store.append(_combat_event(combat_id, attacker.runtime_id, target.runtime_id, world_state))
				break  # Only one combat per location per phase


func _combat_event(combat_runtime_id: int, attacker_id: int, target_id: int, world_state: WorldState) -> Variant:
	var event := DomainEvent.new()
	event.event_id = world_state.allocate_runtime_id()
	event.event_type = &"combat_initiated"
	event.world_tick = world_state.absolute_sim_tick
	event.result_code = &"combat_started"
	event.structured_payload = {
		"combat_runtime_id": combat_runtime_id,
		"attacker_runtime_id": attacker_id,
		"target_runtime_id": target_id,
	}
	var attacker: Variant = world_state.characters.get_character(attacker_id)
	var target: Variant = world_state.characters.get_character(target_id)
	event.actor_ids = [attacker_id, target_id]
	event.order_key = StableOrderKey.new()
	event.order_key.due_sim_tick = world_state.absolute_sim_tick
	event.order_key.simulation_phase_priority = 0
	event.order_key.event_type_priority = 0
	event.order_key.source_runtime_id = attacker_id
	event.order_key.creation_sequence = world_state.allocate_creation_sequence()
	return event
