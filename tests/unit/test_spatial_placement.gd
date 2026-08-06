extends RefCounted

## 6B.6 布点机制：地点锚定到所属宏格 5×5 亚格块内、同块内不碰撞、内容点有坐标、重开一致。
const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")

func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		return ["6B.6 配置加载失败：%s" % " | ".join(config_result.errors)]
	var catalog: ConfigCatalog = config_result.catalog
	var world := WorldState.new()
	world.initialize(271828, catalog.data_version, catalog.manifest_hash)
	var berr: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not berr.is_empty():
		return ["6B.6 建局失败：%s" % " | ".join(berr)]

	var used_in_cell: Dictionary = {}
	var content_count := 0
	for loc_data: Dictionary in world.map_state.to_canonical_dict()["locations"]:
		var sx: int = int(loc_data["subgrid_x"])
		var sy: int = int(loc_data["subgrid_y"])
		var cell_id: int = int(loc_data["cell_runtime_id"])
		_check(failures, SGS.is_valid_subgrid(sx, sy), "地点亚格坐标应合法：%s。" % str(loc_data["definition_id"]))
		# 亚格必须落在所属宏格的 5×5 块内
		var cell: Variant = world.map_state.get_cell(cell_id)
		var base_x: int = cell.x * SGS.SUBGRID_PER_MACRO
		var base_y: int = cell.y * SGS.SUBGRID_PER_MACRO
		_check(failures, sx >= base_x and sx <= base_x + 4 and sy >= base_y and sy <= base_y + 4,
			"地点亚格应落在其宏格 5×5 块内：%s。" % str(loc_data["definition_id"]))
		var key: String = "%d:%d,%d" % [cell_id, sx, sy]
		_check(failures, not used_in_cell.has(key), "同宏格内不应有两个地点共用同一亚格：%s。" % key)
		used_in_cell[key] = true
		if String(loc_data["location_type"]) in ["resource_site", "challenge_site"]:
			content_count += 1
	_check(failures, content_count >= 3, "应至少存在资源/挑战内容点（实际=%d）。" % content_count)

	# 确定性：同种子重开应得到完全一致的坐标集合
	var world2 := WorldState.new()
	world2.initialize(271828, catalog.data_version, catalog.manifest_hash)
	var berr2: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world2, catalog)
	if not berr2.is_empty():
		failures.append_array(berr2)
	else:
		var a: Array = _sorted_coords(world)
		var b: Array = _sorted_coords(world2)
		_check(failures, a == b, "同种子重开亚格坐标集合应完全一致。")
	return failures


func _sorted_coords(world: Variant) -> Array:
	var arr: Array = []
	for loc_data: Dictionary in world.map_state.to_canonical_dict()["locations"]:
		arr.append("%s:%d,%d" % [String(loc_data["definition_id"]), int(loc_data["subgrid_x"]), int(loc_data["subgrid_y"])])
	arr.sort()
	return arr


func _check(failures: Array[String], cond: bool, msg: String) -> void:
	if not cond:
		failures.append("6B.6 布点: " + msg)
