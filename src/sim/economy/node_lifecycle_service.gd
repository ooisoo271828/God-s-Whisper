class_name NodeLifecycleService
extends RefCounted

## 节点生命周期（掉落池经济重做 §4.3）：月度维护枯竭点的冷却与异位置生。
## - 冷却到期后重置 remaining_uses（uses_min~uses_max 确定性重抽）
## - 异位置生：在原群组内随机迁移到未占用亚格（每 tier 总数守恒，不增删地点）
## - 挂在 simulation_orchestrator._apply_start_month

const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")
const DROP_STREAM: StringName = &"node_drop"
const MAX_RESPAWN_ATTEMPTS: int = 64

var _group_by_id: Dictionary = {}


func _init(catalog: ConfigCatalog) -> void:
	for row: Dictionary in catalog.get_csv_rows(&"node_groups"):
		_group_by_id[StringName(row["group_id"])] = row


## 每月调用：处理所有冷却到期的枯竭点。
func process_month(world_state: WorldState) -> Dictionary:
	var month_index: int = int(world_state.flow_state.month_index)
	var refreshed: int = 0
	var relocated: int = 0
	var errors: Array[String] = []
	for location_runtime_id: int in world_state.map_state.get_all_location_runtime_ids():
		var location: Variant = world_state.map_state.get_location(location_runtime_id)
		if location == null:
			continue
		if location.depleted_until_month < 0:
			continue
		if month_index < location.depleted_until_month:
			continue
		# 冷却到期：重置次数 + 异位置生。
		var group: Dictionary = _group_by_id.get(StringName(location.node_group_id), {})
		if group.is_empty():
			errors.append("枯竭点缺少群组：%s" % location.definition_id)
			location.depleted_until_month = month_index + 12
			continue
		var uses_min: int = int(group.get("uses_min", 1))
		var uses_max: int = int(group.get("uses_max", uses_min))
		location.remaining_uses = _next_uses(world_state, uses_min, uses_max)
		location.depleted_until_month = -1
		refreshed += 1
		if _relocate(world_state, location):
			relocated += 1
	return {"refreshed": refreshed, "relocated": relocated, "errors": errors}


func _next_uses(world_state: WorldState, uses_min: int, uses_max: int) -> int:
	if uses_max <= uses_min:
		return uses_min
	return world_state.random_streams.next_int_range(&"node_drop", uses_min, uses_max + 1)


## 异位置生：在原群组内随机挑一个未占用亚格；失败保持原位（不增删地点）。
func _relocate(world_state: WorldState, location: Variant) -> bool:
	var map_state: Variant = world_state.map_state
	for attempt: int in range(MAX_RESPAWN_ATTEMPTS):
		var ax: int = world_state.random_streams.next_int_range(&"node_drop", 0, SGS.SUBGRID_GRID)
		var ay: int = world_state.random_streams.next_int_range(&"node_drop", 0, SGS.SUBGRID_GRID)
		if not SGS.is_valid_subgrid(ax, ay):
			continue
		var existing: Array = map_state.get_location_ids_at_subgrid(ax, ay)
		if not existing.is_empty():
			continue
		var macro: Vector2i = SGS.subgrid_to_macro(ax, ay)
		var cell: Variant = map_state.get_cell_by_coordinate(macro.x, macro.y)
		if cell == null:
			continue
		if map_state.relocate_location(int(location.runtime_id), int(cell.runtime_id), ax, ay):
			# 同步该地点上角色的宏格与亚格归属（地点迁移，其上人物随地点走）。
			#
			# 必须覆盖死者：不变量 location.cell_runtime_id == character.cell_runtime_id
			# 由 character_state_collection.validate_references 对**全部**人物校验，不区分生死；
			# 死者仍挂在该地点索引上，若只同步活人，节点异位再生后死者的 cell 会僵在旧宏格，
			# 读档校验即报"人物N的格子与地点所属格子不一致"（2026-08-09 实测 char 355/356 于第 59 月触发）。
			var char_ids: Array[int] = world_state.characters.get_runtime_ids_at_location(int(location.runtime_id))
			for char_id: int in char_ids:
				var character: Variant = world_state.characters.get_character(char_id)
				if character == null:
					continue
				character.cell_runtime_id = int(cell.runtime_id)
				character.subgrid_x = ax
				character.subgrid_y = ay
			return true
	return false
