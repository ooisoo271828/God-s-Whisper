class_name WorldState
extends RefCounted

const MAP_STATE_SCRIPT := preload("res://src/sim/state/map/map_state.gd")
const CHARACTER_COLLECTION_SCRIPT := preload("res://src/sim/state/characters/character_state_collection.gd")
const ORGANIZATION_COLLECTION_SCRIPT := preload("res://src/sim/state/organizations/organization_state_collection.gd")
const FLOW_STATE_SCRIPT := preload("res://src/sim/state/flow/simulation_flow_state.gd")
const ITEM_COLLECTION_SCRIPT := preload("res://src/sim/state/items/world_item_collection.gd")

const COMBAT_SERVICE_SCRIPT := preload("res://src/sim/combat/combat_service.gd")
const RUMOR_FIELD_COLLECTION_SCRIPT := preload("res://src/sim/state/world/rumor_field_collection.gd")
const TRACE_COLLECTION_SCRIPT := preload("res://src/sim/state/world/perceptible_trace_collection.gd")
const DC := preload("res://src/sim/divine/divine_command.gd")

var world_seed: int = 0
var is_initialized: bool = false
var sim_clock: SimClock
var runtime_id_allocator: RuntimeIdAllocator
var random_streams: RandomStreamService
var event_store: DomainEventStore
var event_queue: StableEventQueue
var map_state
var characters
var organizations
var flow_state
var items
var trade_offers: Array[Dictionary] = []
var time_state_version: int = 0
var creation_sequence: int = 0
var scenario_definition_id: StringName = &""
var last_recruitment_batch_absolute_year: int = 0
var recruitment_batch_count: int = 0
var combat_service: Variant  # CombatService
var rumor_fields: Variant  # RumorFieldCollection
var traces: Variant  # PerceptibleTraceCollection（批次5 / 5E 可感知点）
var combat_enabled: bool = false  # 默认关闭；真实模拟入口（SimulationSession）开启，固定场景测试保持关闭
var hatred_entries: Array[Dictionary] = []  # 复仇仇恨表 {hater_runtime_id, target_runtime_id, established_sim_tick, reason}
var pending_divine_commands: Array[DC] = []  # 月报后窗口提交、下月 start_month 时应用的神灵干预命令队列
var territory_wars: Dictionary = {}  # 领地争夺战运行时态（按 cell_runtime_id 索引）；不入 data_manifest 契约
var territory_protection_until: Dictionary = {}  # 领地保护期（按 cell_runtime_id → tick）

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
	map_state = MAP_STATE_SCRIPT.new()
	characters = CHARACTER_COLLECTION_SCRIPT.new()
	organizations = ORGANIZATION_COLLECTION_SCRIPT.new()
	flow_state = FLOW_STATE_SCRIPT.new()
	items = ITEM_COLLECTION_SCRIPT.new()
	trade_offers = []
	time_state_version = 0
	creation_sequence = 0
	scenario_definition_id = &""
	last_recruitment_batch_absolute_year = 0
	recruitment_batch_count = 0
	combat_service = COMBAT_SERVICE_SCRIPT.new()
	rumor_fields = RUMOR_FIELD_COLLECTION_SCRIPT.new()
	traces = TRACE_COLLECTION_SCRIPT.new()
	hatred_entries.clear()
	pending_divine_commands.clear()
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


func move_character(character_runtime_id: int, target_location_runtime_id: int) -> bool:
	var character: Variant = characters.get_character(character_runtime_id)
	var target_location: Variant = map_state.get_location(target_location_runtime_id)
	if character == null or target_location == null:
		return false
	var origin_location_runtime_id: int = character.location_runtime_id
	if not map_state.move_character_between_locations(character_runtime_id, origin_location_runtime_id, target_location_runtime_id):
		return false
	if characters.move_character(character_runtime_id, target_location_runtime_id, target_location.cell_runtime_id):
		# 6B.4：到达即锚定到目标地点亚格坐标（亚格是权威位置）。
		character.subgrid_x = target_location.subgrid_x
		character.subgrid_y = target_location.subgrid_y
		return true
	map_state.move_character_between_locations(character_runtime_id, target_location_runtime_id, origin_location_runtime_id)
	return false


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
