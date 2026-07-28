class_name RuntimeIdAllocator
extends RefCounted

const INVALID_RUNTIME_ID: int = 0
const FIRST_RUNTIME_ID: int = 1
const MAX_RUNTIME_ID: int = 9223372036854775807

var _next_runtime_id: int = FIRST_RUNTIME_ID
var _is_exhausted: bool = false

var next_runtime_id: int:
	get:
		return INVALID_RUNTIME_ID if _is_exhausted else _next_runtime_id

var is_exhausted: bool:
	get:
		return _is_exhausted


func reset() -> void:
	_next_runtime_id = FIRST_RUNTIME_ID
	_is_exhausted = false


func allocate() -> int:
	if _is_exhausted:
		return INVALID_RUNTIME_ID
	var allocated_id := _next_runtime_id
	if _next_runtime_id == MAX_RUNTIME_ID:
		_is_exhausted = true
	else:
		_next_runtime_id += 1
	return allocated_id


func restore_next_runtime_id(value: int) -> bool:
	if value < FIRST_RUNTIME_ID:
		return false
	_next_runtime_id = value
	_is_exhausted = false
	return true
