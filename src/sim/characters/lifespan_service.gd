class_name LifespanService
extends RefCounted

const DEATH_SCRIPT := preload("res://src/sim/characters/character_death_service.gd")

var _death: RefCounted = DEATH_SCRIPT.new()


func settle(world_state: WorldState) -> Dictionary:
	var errors: Array[String] = []
	var event_specs: Array[Dictionary] = []
	for character_runtime_id: int in world_state.characters.get_runtime_ids():
		var character: Variant = world_state.characters.get_character(character_runtime_id)
		if character.life_state != &"alive":
			continue
		var cultivation: Variant = character.cultivation_state
		var delta_ticks: int = world_state.absolute_sim_tick - cultivation.last_lifespan_settled_sim_tick
		if delta_ticks <= 0:
			continue
		cultivation.remaining_lifespan_sim_ticks = maxi(0, cultivation.remaining_lifespan_sim_ticks - delta_ticks)
		cultivation.last_lifespan_settled_sim_tick = world_state.absolute_sim_tick
		cultivation.state_version += 1
		if cultivation.remaining_lifespan_sim_ticks == 0:
			var result: Dictionary = _death.settle_death(world_state, character.runtime_id, &"lifespan_exhausted")
			errors.append_array(result.get("errors", []))
			event_specs.append_array(result.get("event_specs", []))
	return {"errors": errors, "event_specs": event_specs}
