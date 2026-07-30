class_name InteractionResolver
extends RefCounted

const TRADE_SCRIPT := preload("res://src/sim/economy/trade_service.gd")
const COMBAT_INITIATION_CHANCE: int = 0  # 0% - disabled by default, set >0 after M5 combat parameter tuning

var _trades: RefCounted


func _init(catalog: ConfigCatalog = null) -> void:
	_trades = TRADE_SCRIPT.new(catalog)


func execute(world_state: WorldState) -> Array[String]:
	var errors: Array[String] = _trades.get_errors()
	if errors.is_empty():
		_trades.expire_due_offers(world_state)
	_attempt_combat_initiations(world_state)
	return errors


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
