class_name AssetTransferService
extends RefCounted

const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")

var _definitions: Dictionary = {}
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	if catalog == null:
		_errors.append("资产转移服务缺少配置目录。")
		return
	for row: Dictionary in catalog.get_csv_rows(&"item_definitions"):
		_definitions[StringName(row["item_id"])] = row


func get_errors() -> Array[String]:
	return _errors.duplicate()


func transfer_custody(world_state: WorldState, item_runtime_id: int, custody_kind: StringName, custody_runtime_id: int, claimant_kind: StringName = &"", claimant_runtime_id: int = -1) -> Dictionary:
	var item: Variant = world_state.items.get_item(item_runtime_id)
	if item == null or item.reserved_trade_runtime_id > 0 or item.reserved_job_runtime_id > 0:
		return _rejected("item_missing_or_reserved")
	var validation := _validate_custody(world_state, item, custody_kind, custody_runtime_id)
	if not validation.is_empty():
		return _rejected(validation)
	if not claimant_kind.is_empty() and not _valid_claimant(world_state, claimant_kind, claimant_runtime_id):
		return _rejected("invalid_claimant")
	_apply_custody(item, custody_kind, custody_runtime_id)
	if not claimant_kind.is_empty():
		item.claimant_kind = claimant_kind
		item.claimant_runtime_id = claimant_runtime_id
	return {"accepted": true, "errors": [] as Array[String], "item_runtime_id": item.runtime_id}


func put_in_container(world_state: WorldState, item_runtime_id: int, container_runtime_id: int) -> Dictionary:
	var item: Variant = world_state.items.get_item(item_runtime_id)
	var container: Variant = world_state.items.get_item(container_runtime_id)
	if item == null or container == null or item.runtime_id == container.runtime_id:
		return _rejected("item_or_container_missing")
	if item.container_capacity > 0 or container.container_capacity <= 0 or container.container_item_runtime_id > 0:
		return _rejected("container_nesting_forbidden")
	if world_state.items.get_items_in_container(container.runtime_id).size() >= container.container_capacity:
		return _rejected("container_capacity_exceeded")
	if not _same_root_custodian(item, container):
		return _rejected("container_not_under_same_custody")
	return transfer_custody(world_state, item_runtime_id, &"container", container_runtime_id)


func split_stack(world_state: WorldState, item_runtime_id: int, quantity: int) -> Dictionary:
	var source: Variant = world_state.items.get_item(item_runtime_id)
	if source == null or not source.is_stackable or source.reserved_trade_runtime_id > 0 or source.reserved_job_runtime_id > 0 or quantity <= 0 or quantity >= source.quantity:
		return _rejected("stack_split_invalid")
	var item := ITEM_SCRIPT.new()
	item.runtime_id = world_state.allocate_runtime_id()
	item.definition_id = source.definition_id
	item.quantity = quantity
	item.owner_character_runtime_id = source.owner_character_runtime_id
	item.location_runtime_id = source.location_runtime_id
	item.container_item_runtime_id = source.container_item_runtime_id
	item.claimant_kind = source.claimant_kind
	item.claimant_runtime_id = source.claimant_runtime_id
	item.is_stackable = true
	item.max_stack = source.max_stack
	item.created_sim_tick = world_state.absolute_sim_tick
	item.source_event_id = source.source_event_id
	source.quantity -= quantity
	if not world_state.items.add(item):
		source.quantity += quantity
		return _rejected("stack_split_add_failed")
	return {"accepted": true, "errors": [] as Array[String], "item_runtime_id": item.runtime_id}


func merge_stacks(world_state: WorldState, target_runtime_id: int, source_runtime_id: int) -> Dictionary:
	var target: Variant = world_state.items.get_item(target_runtime_id)
	var source: Variant = world_state.items.get_item(source_runtime_id)
	if target == null or source == null or target.runtime_id == source.runtime_id:
		return _rejected("stack_missing")
	if not target.is_stackable or not source.is_stackable or target.definition_id != source.definition_id:
		return _rejected("stack_definition_mismatch")
	if target.owner_character_runtime_id != source.owner_character_runtime_id or target.location_runtime_id != source.location_runtime_id or target.container_item_runtime_id != source.container_item_runtime_id:
		return _rejected("stack_custody_mismatch")
	if target.claimant_kind != source.claimant_kind or target.claimant_runtime_id != source.claimant_runtime_id or target.quantity + source.quantity > target.max_stack:
		return _rejected("stack_claim_or_capacity_mismatch")
	if target.reserved_trade_runtime_id > 0 or source.reserved_trade_runtime_id > 0 or target.reserved_job_runtime_id > 0 or source.reserved_job_runtime_id > 0:
		return _rejected("stack_reserved")
	target.quantity += source.quantity
	world_state.items.remove(source.runtime_id)
	return {"accepted": true, "errors": [] as Array[String], "item_runtime_id": target.runtime_id}


func transfer_reserved_trade_item(world_state: WorldState, item_runtime_id: int, trade_runtime_id: int, custody_kind: StringName, custody_runtime_id: int, claimant_kind: StringName, claimant_runtime_id: int) -> Dictionary:
	var item: Variant = world_state.items.get_item(item_runtime_id)
	if item == null or item.reserved_trade_runtime_id != trade_runtime_id:
		return _rejected("trade_reservation_mismatch")
	var validation := _validate_custody(world_state, item, custody_kind, custody_runtime_id)
	if not validation.is_empty() or not _valid_claimant(world_state, claimant_kind, claimant_runtime_id):
		return _rejected("trade_transfer_target_invalid")
	_apply_custody(item, custody_kind, custody_runtime_id)
	item.claimant_kind = claimant_kind
	item.claimant_runtime_id = claimant_runtime_id
	item.reserved_trade_runtime_id = 0
	return {"accepted": true, "errors": [] as Array[String], "item_runtime_id": item.runtime_id}


func _validate_custody(world_state: WorldState, item: Variant, kind: StringName, runtime_id: int) -> String:
	if runtime_id <= 0:
		return "invalid_custody_runtime_id"
	if kind == &"character":
		return "" if world_state.characters.has_character(runtime_id) else "unknown_custody_character"
	if kind == &"location":
		return "" if world_state.map_state.has_location(runtime_id) else "unknown_custody_location"
	if kind == &"container":
		var container: Variant = world_state.items.get_item(runtime_id)
		if container == null or container.container_capacity <= 0 or item.container_capacity > 0:
			return "invalid_custody_container"
		if world_state.items.get_items_in_container(runtime_id).size() >= container.container_capacity:
			return "container_capacity_exceeded"
		return ""
	return "unknown_custody_kind"


func _apply_custody(item: Variant, kind: StringName, runtime_id: int) -> void:
	item.owner_character_runtime_id = runtime_id if kind == &"character" else 0
	item.location_runtime_id = runtime_id if kind == &"location" else 0
	item.container_item_runtime_id = runtime_id if kind == &"container" else 0


func _valid_claimant(world_state: WorldState, kind: StringName, runtime_id: int) -> bool:
	if kind == &"unowned":
		return runtime_id == 0
	if kind == &"character":
		return world_state.characters.has_character(runtime_id)
	if kind == &"organization":
		return world_state.organizations.get_organization(runtime_id) != null
	return false


func _same_root_custodian(item: Variant, container: Variant) -> bool:
	return (item.owner_character_runtime_id > 0 and item.owner_character_runtime_id == container.owner_character_runtime_id) or (item.location_runtime_id > 0 and item.location_runtime_id == container.location_runtime_id)


func _rejected(reason: String) -> Dictionary:
	return {"accepted": false, "errors": [] as Array[String], "reason_code": reason}
