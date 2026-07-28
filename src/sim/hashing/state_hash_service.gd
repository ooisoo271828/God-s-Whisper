class_name StateHashService
extends RefCounted

const STATE_HASH_SCHEMA_VERSION: String = "state-hash-v1"


func calculate(world_state: WorldState, config_catalog: ConfigCatalog) -> String:
	return CanonicalJsonSerializer.sha256(build_canonical_state(world_state, config_catalog))


func build_canonical_state(world_state: WorldState, config_catalog: ConfigCatalog) -> Dictionary:
	return {
		"calendar_profile_id": String(config_catalog.calendar_profile_id),
		"calendar_profile_version": config_catalog.calendar_profile_version,
		"creation_sequence": world_state.creation_sequence,
		"data_manifest_hash": config_catalog.manifest_hash,
		"data_version": config_catalog.data_version,
		"events": world_state.event_store.to_canonical_array(),
		"next_runtime_id": world_state.runtime_id_allocator.next_runtime_id,
		"pending_events": world_state.event_queue.to_canonical_array(),
		"random": world_state.random_streams.get_authoritative_state_snapshot(),
		"rules_version": ConfigService.CURRENT_RULES_VERSION,
		"sim_tick": world_state.absolute_sim_tick,
		"state_hash_schema_version": STATE_HASH_SCHEMA_VERSION,
		"time_state_version": world_state.time_state_version,
		"world_seed": world_state.world_seed,
	}
