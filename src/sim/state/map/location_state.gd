class_name LocationState
extends RefCounted

const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")

var runtime_id: int = 0
var definition_id: StringName = &""
var display_name: String = ""
var location_type: StringName = &""
var cell_runtime_id: int = 0
var subgrid_x: int = 0   # 6B：地点锚定的权威亚格坐标
var subgrid_y: int = 0
var is_primary: bool = false
var content_tags: Array[StringName] = []
var route_runtime_ids: Array[int] = []
var character_runtime_ids: Array[int] = []
# 节点经济（掉落池重做）：群组绑定、剩余可成功执行次数、枯竭冷却到期月。
var node_group_id: StringName = &""
var remaining_uses: int = 0          # 0 = 枯竭
var depleted_until_month: int = -1   # -1 = 未枯竭


func to_canonical_dict() -> Dictionary:
	var tags: Array[String] = []
	for tag: StringName in content_tags:
		tags.append(String(tag))
	tags.sort()
	var routes := route_runtime_ids.duplicate()
	routes.sort()
	var characters := character_runtime_ids.duplicate()
	characters.sort()
	return {
		"cell_runtime_id": cell_runtime_id,
		"subgrid_x": subgrid_x,
		"subgrid_y": subgrid_y,
		"character_runtime_ids": characters,
		"content_tags": tags,
		"definition_id": String(definition_id),
		"depleted_until_month": depleted_until_month,
		"display_name": display_name,
		"is_primary": is_primary,
		"location_type": String(location_type),
		"node_group_id": String(node_group_id),
		"remaining_uses": remaining_uses,
		"route_runtime_ids": routes,
		"runtime_id": runtime_id,
	}
