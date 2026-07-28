class_name WorldState
extends RefCounted

var world_seed: int = 0
var is_initialized: bool = false
var sim_clock: SimClock
var runtime_id_allocator: RuntimeIdAllocator
var random_streams: RandomStreamService
var event_store: DomainEventStore
var event_queue: StableEventQueue
var time_state_version: int = 0
var creation_sequence: int = 0

var absolute_sim_tick: int:
	get:
		return 0 if sim_clock == null else sim_clock.absolute_sim_tick


func initialize(seed: int, data_version: String = "", data_manifest_hash: String = "") -> void:
	sim_clock = SimClock.new()
	sim_clock.reset()
	runtime_id_allocator = RuntimeIdAllocator.new()
	runtime_id_allocator.reset()
	random_streams = RandomStreamService.new()
	random_streams.initialize(seed)
	event_store = DomainEventStore.new()
	event_queue = StableEventQueue.new()
	time_state_version = 0
	creation_sequence = 0
	world_seed = seed
	is_initialized = true
	_record_world_initialized_event(data_version, data_manifest_hash)


func apply_time_advance(delta_sim_ticks: int) -> bool:
	if not is_initialized or sim_clock == null:
		return false
	if not sim_clock.advance_by(delta_sim_ticks):
		return false
	time_state_version += 1
	return true


func allocate_runtime_id() -> int:
	if not is_initialized or runtime_id_allocator == null:
		return RuntimeIdAllocator.INVALID_RUNTIME_ID
	return runtime_id_allocator.allocate()


func draw_random_u32(stream_name: StringName) -> int:
	if not is_initialized or random_streams == null:
		return -1
	return random_streams.next_u32(stream_name)


func allocate_creation_sequence() -> int:
	creation_sequence += 1
	return creation_sequence


func _record_world_initialized_event(data_version: String, data_manifest_hash: String) -> void:
	var event := DomainEvent.new()
	event.event_id = allocate_runtime_id()
	event.event_type = &"world_initialized"
	event.world_tick = absolute_sim_tick
	event.result_code = &"world_ready"
	event.structured_payload = {
		"data_manifest_hash": data_manifest_hash,
		"data_version": data_version,
		"random_algorithm_version": String(RandomStreamService.ALGORITHM_VERSION),
		"world_seed": world_seed,
	}
	event.order_key = StableOrderKey.new()
	event.order_key.due_sim_tick = absolute_sim_tick
	event.order_key.simulation_phase_priority = 0
	event.order_key.event_type_priority = 0
	event.order_key.source_runtime_id = 0
	event.order_key.creation_sequence = allocate_creation_sequence()
	event_store.append(event)
