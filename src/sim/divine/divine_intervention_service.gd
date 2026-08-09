class_name DivineInterventionService
extends RefCounted

const DETERMINISTIC_SORT := preload("res://src/sim/ordering/deterministic_sort.gd")

## 神灵干预结算服务
## 负责：可投放物品库读取、两类干预的合法性校验、队列入队、以及下月 start_month 时应用 pending 命令。
## 设计原则（MVP 总纲 §6.11 / 神灵干预文档）：
##   - 干预只改变世界前提，不保证玩家意图实现；
##   - 不指定人物相信/行动/成功/失败/死亡；
##   - 每次干预都生成带神灵命令因果标记的结构化事件。

const DIVINE_DROP_LIBRARY_ID: StringName = &"divine_drop_item_library"
const WOUND_INJURY_SEVERITY: int = 85
const WOUND_SURVIVING_HP_FRACTION: float = 0.15

const STABLE_ORDER_KEY_SCRIPT := preload("res://src/sim/ordering/stable_order_key.gd")
const DC := preload("res://src/sim/divine/divine_command.gd")
const ITEM_STATE_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const DOMAIN_EVENT_SCRIPT := preload("res://src/sim/events/domain_event.gd")

var _catalog: ConfigCatalog


func _init(catalog: ConfigCatalog) -> void:
	_catalog = catalog


## 读取设计师预定义的可投放物品库（definition_id 列表）。
func get_droppable_item_definition_ids() -> Array[StringName]:
	var result: Array[StringName] = []
	for row: Dictionary in _catalog.get_csv_rows(DIVINE_DROP_LIBRARY_ID):
		var did: String = row.get("item_definition_id", "")
		if not did.is_empty():
			result.append(StringName(did))
	# StringName 默认排序比的是驻留指针地址，会随进程历史漂移；必须按字典序。
	DETERMINISTIC_SORT.string_names_in_place(result)
	return result


func is_droppable(item_definition_id: StringName) -> bool:
	for did: StringName in get_droppable_item_definition_ids():
		if did == item_definition_id:
			return true
	return false


## drop_item 合法性校验：物品须在可投放库内、目标格存在且有可用仓储地点。
func validate_drop_item(world_state: WorldState, item_definition_id: StringName, cell_runtime_id: int) -> StringName:
	if item_definition_id.is_empty():
		return &"divine_drop_empty_item"
	if not is_droppable(item_definition_id):
		return &"divine_drop_item_not_in_library"
	var cell: Variant = world_state.map_state.get_cell(cell_runtime_id)
	if cell == null:
		return &"divine_drop_cell_not_found"
	if cell.storage_location_runtime_id <= 0:
		return &"divine_drop_cell_no_storage"
	return &""


## wound 合法性校验：目标人物须存在且非死亡。
func validate_wound(world_state: WorldState, character_runtime_id: int) -> StringName:
	var character: Variant = world_state.characters.get_character(character_runtime_id)
	if character == null:
		return &"divine_wound_character_not_found"
	if character.life_state == &"dead":
		return &"divine_wound_character_dead"
	return &""


func enqueue(world_state: WorldState, command: DC) -> void:
	world_state.pending_divine_commands.append(command)


## 下月 start_month 时应用所有 pending 神灵命令（按 command_id 排序保证确定性）。
## source_command_id 用于事件溯源：本次应用的神灵命令可追溯到触发下月开始的 start_month 命令。
func apply_pending(world_state: WorldState, source_command_id: int, result: CommandExecutionResult) -> void:
	var commands: Array[DC] = world_state.pending_divine_commands.duplicate()
	commands.sort_custom(func(left: DC, right: DC) -> bool: return left.command_id < right.command_id)
	world_state.pending_divine_commands.clear()
	for cmd: DC in commands:
		if not cmd.is_valid_shape():
			continue
		if cmd.intervention_type == DC.TYPE_DROP_ITEM:
			_apply_drop_item(world_state, cmd, source_command_id, result)
		elif cmd.intervention_type == DC.TYPE_WOUND:
			_apply_wound(world_state, cmd, source_command_id, result)


func _apply_drop_item(world_state: WorldState, cmd: DC, source_command_id: int, result: CommandExecutionResult) -> void:
	var cell: Variant = world_state.map_state.get_cell(cmd.target_cell_runtime_id)
	if cell == null or cell.storage_location_runtime_id <= 0:
		return
	var item: Variant = ITEM_STATE_SCRIPT.new()
	item.runtime_id = world_state.allocate_runtime_id()
	item.definition_id = cmd.item_definition_id
	item.quantity = 1
	item.is_stackable = false
	item.max_stack = 1
	item.owner_character_runtime_id = 0
	item.location_runtime_id = cell.storage_location_runtime_id
	item.claimant_kind = &"unowned"
	item.claimant_runtime_id = 0
	item.created_sim_tick = world_state.absolute_sim_tick
	world_state.items.add(item)
	var event := _make_event(world_state, source_command_id, &"divine_intervention", &"divine_drop_item_applied", 35, {
		"divine_command_id": cmd.command_id,
		"intervention_type": "drop_item",
		"item_runtime_id": item.runtime_id,
		"item_definition_id": String(cmd.item_definition_id),
		"cell_runtime_id": cmd.target_cell_runtime_id,
		"storage_location_runtime_id": cell.storage_location_runtime_id,
	}, [], [cmd.target_cell_runtime_id])
	world_state.event_store.append(event)
	result.add_event(event)


func _apply_wound(world_state: WorldState, cmd: DC, source_command_id: int, result: CommandExecutionResult) -> void:
	var character: Variant = world_state.characters.get_character(cmd.target_character_runtime_id)
	if character == null or character.life_state == &"dead":
		return
	var vital: Variant = character.vital_state
	var new_hp: int = maxi(1, int(round(float(vital.current_hp) * WOUND_SURVIVING_HP_FRACTION)))
	vital.current_hp = new_hp
	vital.injury_severity = WOUND_INJURY_SEVERITY
	# 健康度按剩余 HP 比例下降，但保持 > 0（定向重伤不致死）。
	var hp_ratio: float = float(new_hp) / maxi(1, vital.max_hp)
	vital.health = maxi(1, int(round(hp_ratio * 100.0)))
	vital.state_version += 1
	var event := _make_event(world_state, source_command_id, &"divine_intervention", &"divine_wound_applied", 35, {
		"divine_command_id": cmd.command_id,
		"intervention_type": "wound",
		"character_runtime_id": cmd.target_character_runtime_id,
		"injury_severity": WOUND_INJURY_SEVERITY,
		"current_hp": vital.current_hp,
		"health": vital.health,
	}, [cmd.target_character_runtime_id], [cmd.target_character_runtime_id])
	world_state.event_store.append(event)
	result.add_event(event)


func _make_event(world_state: WorldState, source_command_id: int, event_type: StringName, result_code: StringName, priority: int, payload: Dictionary, actor_ids: Array, target_ids: Array) -> DomainEvent:
	var event: DomainEvent = DOMAIN_EVENT_SCRIPT.new()
	event.event_id = world_state.allocate_runtime_id()
	event.event_type = event_type
	event.world_tick = world_state.absolute_sim_tick
	event.source_command_id = source_command_id
	event.result_code = result_code
	event.structured_payload = payload
	event.actor_ids = PackedInt64Array(actor_ids)
	event.target_ids = PackedInt64Array(target_ids)
	event.order_key = STABLE_ORDER_KEY_SCRIPT.new()
	event.order_key.due_sim_tick = event.world_tick
	event.order_key.simulation_phase_priority = world_state.flow_state.phase_index
	event.order_key.event_type_priority = priority
	event.order_key.source_runtime_id = 0
	event.order_key.creation_sequence = world_state.allocate_creation_sequence()
	return event
