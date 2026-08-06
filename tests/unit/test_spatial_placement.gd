extends RefCounted

## 6B.6 布点机制：地点锚定到所属宏格 5×5 亚格块内、同块内不碰撞、内容点有坐标、重开一致。
## 并覆盖 21+21 内容网络的数量、档位、避让领地、并行不同格、可达与密度。
const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")

const EXPECTED_TIER_COUNTS := {"a": 3, "b": 6, "c": 12}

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
	var used_subgrid_global: Dictionary = {}
	var content_count := 0
	var resource_cells: Dictionary = {}
	var challenge_cells: Dictionary = {}
	var tier_counts: Dictionary = {
		"resource_tier_a": 0, "resource_tier_b": 0, "resource_tier_c": 0,
		"challenge_tier_a": 0, "challenge_tier_b": 0, "challenge_tier_c": 0,
	}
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
		# 全图层面也不得有两个地点共用同一亚格（亚格是权威地址空间）
		var gkey: String = SGS.subgrid_key(sx, sy)
		_check(failures, not used_subgrid_global.has(gkey),
			"全图不应有两个地点共用同一亚格：%s（%s 与 %s）。" % [gkey, str(used_subgrid_global.get(gkey, "")), str(loc_data["definition_id"])])
		used_subgrid_global[gkey] = str(loc_data["definition_id"])

		var location_type: String = String(loc_data["location_type"])
		if location_type in ["resource_site", "challenge_site"]:
			content_count += 1
			var owner: int = int(cell.owner_organization_runtime_id)
			_check(failures, owner <= 0,
				"内容点必须避开宗门领地：%s 落在被占宏格(%d,%d)。" % [str(loc_data["definition_id"]), cell.x, cell.y])
			if location_type == "resource_site":
				_check(failures, not resource_cells.has(cell_id), "同宏格不应有两个资源点：cell=%d。" % cell_id)
				resource_cells[cell_id] = Vector2i(sx, sy)
			else:
				_check(failures, not challenge_cells.has(cell_id), "同宏格不应有两个挑战点：cell=%d。" % cell_id)
				challenge_cells[cell_id] = Vector2i(sx, sy)
		for raw_tag: Variant in loc_data["content_tags"]:
			var tag: String = String(raw_tag)
			if tier_counts.has(tag):
				tier_counts[tag] = int(tier_counts[tag]) + 1

	# 数量与档位：资源点 / 挑战点各 21 个，A/B/C = 3/6/12
	for network: String in ["resource", "challenge"]:
		var total := 0
		for tier: String in ["a", "b", "c"]:
			var tag: String = "%s_tier_%s" % [network, tier]
			var actual: int = int(tier_counts[tag])
			var expected: int = int(EXPECTED_TIER_COUNTS[tier])
			_check(failures, actual == expected, "%s 应为 %d 个（实际=%d）。" % [tag, expected, actual])
			total += actual
		_check(failures, total == 21, "%s 点总数应为 21（实际=%d）。" % [network, total])
	_check(failures, content_count == 42, "资源点+挑战点应共 42 个（实际=%d）。" % content_count)

	# 并行网络：允许同宏格共存，但必须是不同亚格
	for cell_id: int in resource_cells.keys():
		if challenge_cells.has(cell_id):
			_check(failures, resource_cells[cell_id] != challenge_cells[cell_id],
				"同宏格的资源点与挑战点不得共用亚格：cell=%d。" % cell_id)

	# 可达：每个内容点都必须与本宏格旅行锚点有路线
	for location: Variant in _iter_locations(world):
		if String(location.location_type) not in ["resource_site", "challenge_site"]:
			continue
		var connected := false
		for route_id: int in location.route_runtime_ids:
			if world.map_state.get_route(route_id) != null:
				connected = true
				break
		_check(failures, connected, "内容点必须至少连一条路线：%s。" % str(location.definition_id))

	# 密度：以荒野宏格计，资源/挑战平均间隔应在合理区间（方案基线约每 3.05 宏格一个）
	var wilderness := 0
	for cell: Variant in _iter_cells(world):
		if int(cell.owner_organization_runtime_id) <= 0:
			wilderness += 1
	var spacing: float = float(wilderness) / 21.0
	_check(failures, spacing >= 1.5 and spacing <= 4.5, "荒野内容密度应在 1.5~4.5 宏格/点（实际=%.2f）。" % spacing)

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


func _iter_locations(world: Variant) -> Array:
	var out: Array = []
	for loc_data: Dictionary in world.map_state.to_canonical_dict()["locations"]:
		out.append(world.map_state.get_location(int(loc_data["runtime_id"])))
	return out


func _iter_cells(world: Variant) -> Array:
	var out: Array = []
	for cell_data: Dictionary in world.map_state.to_canonical_dict()["cells"]:
		out.append(world.map_state.get_cell(int(cell_data["runtime_id"])))
	return out


func _sorted_coords(world: Variant) -> Array:
	var arr: Array = []
	for loc_data: Dictionary in world.map_state.to_canonical_dict()["locations"]:
		arr.append("%s:%d,%d" % [String(loc_data["definition_id"]), int(loc_data["subgrid_x"]), int(loc_data["subgrid_y"])])
	arr.sort()
	return arr


func _check(failures: Array[String], cond: bool, msg: String) -> void:
	if not cond:
		failures.append("6B.6 布点: " + msg)
