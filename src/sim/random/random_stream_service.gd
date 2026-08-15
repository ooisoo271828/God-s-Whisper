class_name RandomStreamService
extends RefCounted

const ALGORITHM_VERSION: StringName = Pcg32Random.ALGORITHM_VERSION
const STREAM_NAMES: Array[StringName] = [
	&"world_generation",
	&"character_planning",
	&"personality",
	&"job_resolution",
	&"wilderness_challenge",
	&"organization",
	&"territory_production",
	&"trade",
	&"territory_expansion",
	&"technique_learning",
	&"cultivation_breakthrough",
	&"population_recruitment",
	&"combat",
	&"combat_initiation",
	&"information",
	&"node_drop",
	&"presentation",
	&"territory_war",
]

var _root_seed: int = 0
var _streams: Dictionary = {}
var _is_initialized: bool = false

var root_seed: int:
	get:
		return _root_seed

var is_initialized: bool:
	get:
		return _is_initialized


func initialize(root_seed_value: int) -> void:
	_root_seed = root_seed_value
	_streams.clear()
	for stream_name: StringName in STREAM_NAMES:
		var seeds := _derive_seed_pair(root_seed_value, stream_name)
		var stream := Pcg32Random.new()
		stream.seed(seeds[0], seeds[1])
		_streams[stream_name] = stream
	_is_initialized = true


func has_stream(stream_name: StringName) -> bool:
	return _streams.has(stream_name)


func get_stream_count() -> int:
	return _streams.size()


func next_u32(stream_name: StringName) -> int:
	var stream := _get_stream(stream_name)
	return -1 if stream == null else stream.next_u32()


func next_bounded(stream_name: StringName, bound: int) -> int:
	var stream := _get_stream(stream_name)
	return -1 if stream == null else stream.next_bounded(bound)


func next_int_range(stream_name: StringName, minimum_inclusive: int, maximum_exclusive: int) -> int:
	var stream := _get_stream(stream_name)
	return minimum_inclusive - 1 if stream == null else stream.next_int_range(minimum_inclusive, maximum_exclusive)


func get_draw_count(stream_name: StringName) -> int:
	var stream := _get_stream(stream_name)
	return -1 if stream == null else stream.draw_count


func get_state_snapshot() -> Dictionary:
	var stream_states: Dictionary = {}
	for stream_name: StringName in STREAM_NAMES:
		var stream := _get_stream(stream_name)
		stream_states[String(stream_name)] = stream.get_state_snapshot()
	return {
		"algorithm_version": String(ALGORITHM_VERSION),
		"root_seed": _root_seed,
		"streams": stream_states,
	}


func get_authoritative_state_snapshot() -> Dictionary:
	var stream_states: Dictionary = {}
	for stream_name: StringName in STREAM_NAMES:
		if stream_name == &"presentation":
			continue
		var stream := _get_stream(stream_name)
		stream_states[String(stream_name)] = stream.get_state_snapshot()
	return {
		"algorithm_version": String(ALGORITHM_VERSION),
		"root_seed": _root_seed,
		"streams": stream_states,
	}


func restore_state(snapshot: Dictionary) -> Array[String]:
	var errors: Array[String] = []
	if snapshot.get("algorithm_version", "") != String(ALGORITHM_VERSION):
		errors.append("随机算法版本不兼容。")
	if not snapshot.get("root_seed") is int:
		errors.append("随机流快照缺少整数root_seed。")
	if not snapshot.get("streams") is Dictionary:
		errors.append("随机流快照缺少streams对象。")
	if not errors.is_empty():
		return errors

	var snapshot_streams: Dictionary = snapshot["streams"]
	if snapshot_streams.size() != STREAM_NAMES.size():
		errors.append("随机流快照必须恰好包含%d个具名流。" % STREAM_NAMES.size())
	var restored_streams: Dictionary = {}
	for stream_name: StringName in STREAM_NAMES:
		var key := String(stream_name)
		if not snapshot_streams.has(key) or not snapshot_streams[key] is Dictionary:
			errors.append("随机流快照缺少或损坏：%s。" % key)
			continue
		var stream := Pcg32Random.new()
		if not stream.restore_state(snapshot_streams[key]):
			errors.append("随机流状态无效：%s。" % key)
		else:
			restored_streams[stream_name] = stream
	for raw_key: Variant in snapshot_streams.keys():
		if not STREAM_NAMES.has(StringName(raw_key)):
			errors.append("随机流快照包含未知流：%s。" % raw_key)
	if not errors.is_empty():
		return errors

	_root_seed = snapshot["root_seed"]
	_streams = restored_streams
	_is_initialized = true
	return errors


func _get_stream(stream_name: StringName) -> Pcg32Random:
	return _streams.get(stream_name) as Pcg32Random


func _derive_seed_pair(root_seed_value: int, stream_name: StringName) -> Array[int]:
	var canonical := "GodsWhisper|pcg32-v1|%d|%s" % [root_seed_value, stream_name]
	var hashing_context := HashingContext.new()
	hashing_context.start(HashingContext.HASH_SHA256)
	hashing_context.update(canonical.to_utf8_buffer())
	var digest := hashing_context.finish()
	return [
		_read_int64_little_endian(digest, 0),
		_read_int64_little_endian(digest, 8),
	]


func _read_int64_little_endian(bytes: PackedByteArray, offset: int) -> int:
	var result: int = 0
	for byte_index: int in range(8):
		result |= int(bytes[offset + byte_index]) << (byte_index * 8)
	return result
