class_name Pcg32Random
extends RefCounted

const ALGORITHM_VERSION: StringName = &"pcg32-v1"
const MULTIPLIER: int = 6364136223846793005
const UINT32_MASK: int = 4294967295
const UINT32_RANGE: int = 4294967296
const MAX_SIGNED_INT64: int = 9223372036854775807

var _state: int = 0
var _increment: int = 1
var _draw_count: int = 0

var state: int:
	get:
		return _state

var increment: int:
	get:
		return _increment

var draw_count: int:
	get:
		return _draw_count


func seed(init_state: int, init_sequence: int) -> void:
	_state = 0
	_increment = (init_sequence << 1) | 1
	_step()
	_state += init_state
	_step()
	_draw_count = 0


func next_u32() -> int:
	var result := _step()
	_draw_count += 1
	return result


func next_bounded(bound: int) -> int:
	if bound <= 0 or bound > UINT32_RANGE:
		return -1
	var threshold: int = (UINT32_RANGE - bound) % bound
	while true:
		var value := next_u32()
		if value >= threshold:
			return value % bound
	return -1


func next_int_range(minimum_inclusive: int, maximum_exclusive: int) -> int:
	if maximum_exclusive <= minimum_inclusive:
		return minimum_inclusive - 1
	var width := maximum_exclusive - minimum_inclusive
	if width > UINT32_RANGE:
		return minimum_inclusive - 1
	var offset := next_bounded(width)
	return minimum_inclusive - 1 if offset < 0 else minimum_inclusive + offset


func get_state_snapshot() -> Dictionary:
	return {
		"state": _state,
		"increment": _increment,
		"draw_count": _draw_count,
	}


func restore_state(snapshot: Dictionary) -> bool:
	if not snapshot.has("state") or not snapshot.has("increment") or not snapshot.has("draw_count"):
		return false
	if not snapshot["state"] is int or not snapshot["increment"] is int or not snapshot["draw_count"] is int:
		return false
	var restored_increment: int = snapshot["increment"]
	var restored_draw_count: int = snapshot["draw_count"]
	if (restored_increment & 1) == 0 or restored_draw_count < 0:
		return false
	_state = snapshot["state"]
	_increment = restored_increment
	_draw_count = restored_draw_count
	return true


func _step() -> int:
	var old_state := _state
	_state = old_state * MULTIPLIER + _increment
	var xorshifted := _logical_right_shift_64(_logical_right_shift_64(old_state, 18) ^ old_state, 27) & UINT32_MASK
	var rotation := _logical_right_shift_64(old_state, 59) & 31
	return ((xorshifted >> rotation) | (xorshifted << ((-rotation) & 31))) & UINT32_MASK


func _logical_right_shift_64(value: int, shift: int) -> int:
	if shift <= 0:
		return value
	if shift >= 64:
		return 0
	if value >= 0:
		return value >> shift
	var mask := MAX_SIGNED_INT64 >> (shift - 1)
	return (value >> shift) & mask
