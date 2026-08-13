class_name CognitionSeedingService
extends RefCounted

## 认知播种（DEC-002 批D′-1，2026-08-09）：统一"角色在某地点习得周边见闻"的口径。
##
## 背景与动机：
##   m1 地图是"星形挂载"拓扑——42 个产出节点与 4 个宗门基地全是度=1 的叶子，
##   仅通过一条路线挂在互联的 travel_anchor 网上。半径 1 跳的旧口径因此存在结构性盲区：
##     - 站在宗门基地：1 跳只到父锚点，可知节点 0 个（2 跳也是 0，要 3 跳才有）。
##     - 站在旅行锚点：1 跳平均只学到 0.62 个节点，68 个锚点里 34 个挂了 0 个节点。
##   实测后果是 42 个产出点仅 24 个曾被任何人知晓、21 个十年零访问，44% 修士不知任何采集点，
##   合法性过滤据此判掉全部 move_resource 候选（no_known_resource_site_to_visit）。
##
##   半径提到 2 跳后，站锚点单次学到的地点数由 4.10 升至 12.69，可越过"锚点—叶子"这层结构屏障。
##   四把尺拍板②（E 空间·第1层）：进一步提至 3 跳。星形拓扑下 3 跳才够到内容节点
##   （2 跳在叶子挂载结构上仍结构性失明），同时一石二鸟解开尺①「取书可达性」——
##   阶段书散落野外，半径够了角色才到得了书，研习链才闭合。
##
## 确定性：逐层 BFS，每层把新发现的地点 id 升序排序后再入队；全部为 int 键，
##   不涉及 StringName 比较，无全局驻留表污染风险。
const DEFAULT_RADIUS: int = 3


## 让角色习得以 origin_location 为中心、radius 跳以内的地点/亚格/路线，以及同地点的其他角色。
## 返回是否发生了认知变更（调用方据此决定是否递增 version）。
static func seed_surroundings(world_state: WorldState, character: Variant, origin_location: Variant, radius: int = DEFAULT_RADIUS) -> bool:
	if character == null or origin_location == null:
		return false
	var cognition: Variant = character.decision_state.cognition
	var before: String = JSON.stringify(cognition.to_canonical_dict())
	cognition.add_known_character(character.runtime_id)
	cognition.add_known_location(origin_location.runtime_id)
	cognition.add_known_cell(origin_location.cell_runtime_id)
	for colocated_id: int in world_state.characters.get_runtime_ids_at_location(origin_location.runtime_id):
		cognition.add_known_character(colocated_id)
	var visited: Dictionary = {origin_location.runtime_id: true}
	var frontier: Array[int] = [origin_location.runtime_id]
	var depth: int = 0
	while depth < radius and not frontier.is_empty():
		var next_frontier: Array[int] = []
		for location_runtime_id: int in frontier:
			var location: Variant = world_state.map_state.get_location(location_runtime_id)
			if location == null:
				continue
			for route_runtime_id: int in location.route_runtime_ids:
				var route: Variant = world_state.map_state.get_route(route_runtime_id)
				if route == null:
					continue
				cognition.add_known_route(route.runtime_id)
				var other_location_id: int = route.to_location_runtime_id if route.from_location_runtime_id == location_runtime_id else route.from_location_runtime_id
				if visited.has(other_location_id):
					continue
				visited[other_location_id] = true
				cognition.add_known_location(other_location_id)
				var other_location: Variant = world_state.map_state.get_location(other_location_id)
				if other_location != null:
					cognition.add_known_cell(other_location.cell_runtime_id)
				next_frontier.append(other_location_id)
		next_frontier.sort()
		frontier = next_frontier
		depth += 1
	return JSON.stringify(cognition.to_canonical_dict()) != before
