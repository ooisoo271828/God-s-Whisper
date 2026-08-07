class_name StateHashService
extends RefCounted

const STATE_HASH_SCHEMA_VERSION: String = "state-hash-v13"
const DC := preload("res://src/sim/divine/divine_command.gd")


func calculate(world_state: WorldState, config_catalog: ConfigCatalog) -> String:
	return CanonicalJsonSerializer.sha256(build_canonical_state(world_state, config_catalog))


func build_canonical_state(world_state: WorldState, config_catalog: ConfigCatalog) -> Dictionary:
	return {
		"calendar_profile_id": String(config_catalog.calendar_profile_id),
		"calendar_profile_version": config_catalog.calendar_profile_version,
		"characters": world_state.characters.to_canonical_array(),
		"combat": world_state.combat_service.to_canonical_array() if world_state.combat_service != null else [],
		"creation_sequence": world_state.creation_sequence,
		"data_manifest_hash": config_catalog.manifest_hash,
		"data_version": config_catalog.data_version,
		"events": world_state.event_store.to_canonical_array(),
		"flow": world_state.flow_state.to_canonical_dict(),
		"hatred_entries": world_state.hatred_entries.duplicate(true),
		"items": world_state.items.to_canonical_array(),
		"last_recruitment_batch_absolute_year": world_state.last_recruitment_batch_absolute_year,
		"map": world_state.map_state.to_canonical_dict(),
		"next_runtime_id": world_state.runtime_id_allocator.next_runtime_id,
		"organizations": world_state.organizations.to_canonical_array(),
		"pending_events": world_state.event_queue.to_canonical_array(),
		"random": world_state.random_streams.get_authoritative_state_snapshot(),
		"recruitment_batch_count": world_state.recruitment_batch_count,
		"rumor_fields": world_state.rumor_fields.to_canonical_array() if world_state.rumor_fields != null else [],
		"traces": world_state.traces.to_canonical_array() if world_state.traces != null else [],
		"rules_version": ConfigService.CURRENT_RULES_VERSION,
		"scenario_definition_id": String(world_state.scenario_definition_id),
		"sim_tick": world_state.absolute_sim_tick,
		"state_hash_schema_version": STATE_HASH_SCHEMA_VERSION,
		"time_state_version": world_state.time_state_version,
		"trade_offers": _canonical_trade_offers(world_state.trade_offers),
		"world_seed": world_state.world_seed,
		"pending_divine_commands": _canonical_divine_commands(world_state.pending_divine_commands),
	}


func _canonical_trade_offers(source: Array[Dictionary]) -> Array[Dictionary]:
	var result := source.duplicate(true)
	result.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return int(left.get("runtime_id", 0)) < int(right.get("runtime_id", 0)))
	return result


func _canonical_divine_commands(commands: Array[DC]) -> Array[Dictionary]:
	var sorted := commands.duplicate()
	sorted.sort_custom(func(left: DC, right: DC) -> bool: return left.command_id < right.command_id)
	var result: Array[Dictionary] = []
	for cmd: DC in sorted:
		result.append(cmd.to_canonical_dict())
	return result
