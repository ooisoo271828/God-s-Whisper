extends RefCounted

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(404)
	if not errors.is_empty():
		return ["查询快照测试初始化失败：%s" % " | ".join(errors)]
	_test_map_snapshots(failures, session)
	_test_character_and_organization_snapshots(failures, session)
	_test_flow_month_and_log_snapshots(failures, session)
	_test_snapshot_mutation_isolated(failures, session)
	return failures


func _test_map_snapshots(failures: Array[String], session: SimulationSession) -> void:
	var overview: RefCounted = session.get_map_overview()
	_expect_equal(failures, overview.width, 8, "地图快照宽度应为8。")
	_expect_equal(failures, overview.height, 8, "地图快照高度应为8。")
	_expect_equal(failures, overview.cells.size(), 64, "地图快照应包含64格。")
	_expect_equal(failures, overview.location_count, 179, "地图快照应汇总179个地点（含 P3-B 新增 64 酒馆）。")
	_expect_equal(failures, overview.route_count, 235, "地图快照应汇总235条路线（含 P3-B 新增酒馆连线）。")
	_expect_equal(failures, overview.character_count, 40, "地图快照应汇总40个人物。")
	_expect_equal(failures, overview.abundance_counts, {"poor": 32, "normal": 19, "rich": 13}, "地图丰度汇总应匹配场景基线。")
	for index: int in range(1, overview.cells.size()):
		var previous: RefCounted = overview.cells[index - 1]
		var current: RefCounted = overview.cells[index]
		if current.y < previous.y or (current.y == previous.y and current.x < previous.x):
			failures.append("地图格快照必须按y→x稳定排序。")
			break
	var taiheng_cell: RefCounted = _find_cell(overview.cells, 2, 1)
	if taiheng_cell == null:
		failures.append("地图快照应包含坐标(2,1)。")
		return
	_expect_equal(failures, taiheng_cell.owner_organization_name, "太衡宗", "太衡主基地格应显示宗门归属。")
	_expect_equal(failures, taiheng_cell.has_organization_base, true, "太衡主基地格应标记基地。")
	var detail: RefCounted = session.get_map_cell_detail(taiheng_cell.runtime_id)
	if detail == null or detail.locations.size() < 2 or detail.characters.is_empty():
		failures.append("主基地格详情应包含锚点、基地地点和人物摘要。")
	var gate_runtime_id: int = 0
	for location: Dictionary in detail.locations:
		if location["definition_id"] == "location_taiheng_gate":
			gate_runtime_id = int(location["runtime_id"])
	var gate: RefCounted = session.get_location_detail(gate_runtime_id)
	if gate == null:
		failures.append("应能查询天衡山门地点详情。")
	else:
		_expect_equal(failures, gate.display_name, "天衡山门", "地点详情应保留显示名称。")
		if gate.adjacent_routes.is_empty() or gate.characters.is_empty():
			failures.append("基地地点详情应包含相邻路线和人物。")
	if session.get_map_cell_detail(999999) != null or session.get_location_detail(999999) != null:
		failures.append("不存在的地图或地点ID应返回null。")


func _test_character_and_organization_snapshots(failures: Array[String], session: SimulationSession) -> void:
	var characters: Array[RefCounted] = session.get_character_summaries()
	_expect_equal(failures, characters.size(), 40, "人物列表快照应包含40人。")
	_assert_runtime_id_sorted(failures, characters, "人物")
	var shen: RefCounted = _find_by_definition_id(characters, &"character_shen_hengyue")
	if shen == null:
		failures.append("人物列表应包含沈衡岳。")
	else:
		_expect_equal(failures, shen.realm_display_name, "紫府", "人物摘要应解析境界名称。")
		_expect_equal(failures, shen.path_display_name, "太虚剑途", "人物摘要应解析道途名称。")
		_expect_equal(failures, shen.organization_display_name, "太衡宗", "人物摘要应解析宗门名称。")
		var detail: RefCounted = session.get_character_detail(shen.runtime_id)
		if detail == null or detail.age_years < 0 or detail.cell_display_name.is_empty():
			failures.append("人物详情应包含有效年龄和所在格名称。")
		else:
			_expect_equal(failures, detail.life_axis_display_name, "壮大宗门", "人物详情应解析人生主轴名称。")
			_expect_equal(failures, detail.long_term_goals.size(), 1, "人物详情应包含一个初始长期目标。")
			_expect_equal(failures, detail.personality_effective.size(), 7, "人物详情应包含七维有效人格（含 sociability）。")
			if not detail.known_character_runtime_ids.has(shen.runtime_id):
				failures.append("人物认知快照应包含自己。")

	var organizations: Array[RefCounted] = session.get_organization_summaries()
	_expect_equal(failures, organizations.size(), 4, "宗门列表快照应包含4个宗门。")
	_assert_runtime_id_sorted(failures, organizations, "宗门")
	var taiheng: RefCounted = _find_by_definition_id(organizations, &"organization_taiheng")
	if taiheng == null:
		failures.append("宗门列表应包含太衡宗。")
	else:
		_expect_equal(failures, taiheng.manager_display_name, "沈衡岳", "宗门摘要应解析管理者名称。")
		_expect_equal(failures, taiheng.member_count, 12, "太衡宗应有12名成员。")
		_expect_equal(failures, taiheng.territory_count, 5, "太衡宗应有5格领地。")
		_expect_equal(failures, taiheng.position_count, 1, "太衡宗摘要应显示一条活动职位。")
		_expect_equal(failures, taiheng.readable_report_count, 1, "太衡宗摘要应显示一条管理者可读报告。")
		var detail: RefCounted = session.get_organization_detail(taiheng.runtime_id)
		_expect_equal(failures, detail.members.size(), 12, "宗门详情成员数应闭合。")
		_expect_equal(failures, detail.territory_cells.size(), 5, "宗门详情领地数应闭合。")
		_expect_equal(failures, detail.positions.size(), 1, "宗门详情应包含真实任职。")
		_expect_equal(failures, detail.positions[0]["display_name"], "宗主", "宗门详情应解析静态职位名称。")
		_expect_equal(failures, detail.positions[0]["holder_display_name"], "沈衡岳", "宗门详情应解析任职者。")
		_expect_equal(failures, detail.reports.size(), 1, "宗门详情只应显示管理者当前可读报告。")
	if session.get_character_detail(999999) != null or session.get_organization_detail(999999) != null:
		failures.append("不存在的人物或宗门ID应返回null。")


func _test_flow_month_and_log_snapshots(failures: Array[String], session: SimulationSession) -> void:
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	controller.set_display_speed(&"fast")
	controller.run_continuously()
	var flow: RefCounted = controller.get_flow_snapshot()
	_expect_equal(failures, flow.is_running_continuously, true, "流程快照应包含非权威连续运行状态。")
	_expect_equal(failures, flow.display_speed, &"fast", "流程快照应包含显示速度。")
	controller.pause()
	controller.run_to_next_month_boundary()
	var month: RefCounted = session.get_month_summary(0)
	_expect_equal(failures, month.status, &"completed", "首月摘要应标记完成。")
	_expect_equal(failures, month.phase_results.size(), 6, "月份摘要应包含六个阶段结果。")
	_expect_equal(failures, month.error_count, 0, "正常月份摘要不应有错误。")
	_expect_equal(failures, month.event_count, 20, "首月摘要应统计16个流程事件和4个组织/人物/Job领域事件。")
	var logs := session.get_formatted_event_log(8)
	if logs.is_empty() or not logs[-1].contains("暂停"):
		failures.append("格式化事件日志应以月末暂停记录收尾。")


func _test_snapshot_mutation_isolated(failures: Array[String], session: SimulationSession) -> void:
	var before_hash: String = session.calculate_state_hash()
	var overview: RefCounted = session.get_map_overview()
	var original_name: String = overview.cells[0].display_name
	overview.cells[0].display_name = "被篡改的快照"
	overview.abundance_counts["poor"] = -1
	var fresh: RefCounted = session.get_map_overview()
	_expect_equal(failures, fresh.cells[0].display_name, original_name, "修改快照对象不得写回权威地图。")
	_expect_equal(failures, fresh.abundance_counts["poor"], 32, "修改快照字典不得写回权威统计。")
	_expect_equal(failures, session.calculate_state_hash(), before_hash, "修改查询快照不得改变权威哈希。")
	var shen: RefCounted = _find_by_definition_id(session.get_character_summaries(), &"character_shen_hengyue")
	var character_detail: RefCounted = session.get_character_detail(shen.runtime_id)
	character_detail.personality_effective["ambition"] = -100
	character_detail.long_term_goals[0]["display_name"] = "被篡改的目标"
	character_detail.known_location_runtime_ids.clear()
	var fresh_character_detail: RefCounted = session.get_character_detail(shen.runtime_id)
	_expect_equal(failures, fresh_character_detail.personality_effective["ambition"], 78, "修改人格快照不得写回权威状态。")
	_expect_equal(failures, fresh_character_detail.long_term_goals[0]["display_name"], "稳固并壮大宗门", "修改目标快照不得写回权威状态。")
	if fresh_character_detail.known_location_runtime_ids.is_empty():
		failures.append("修改认知快照不得清空权威认知。")
	var organizations: Array[RefCounted] = session.get_organization_summaries()
	var taiheng: RefCounted = _find_by_definition_id(organizations, &"organization_taiheng")
	var organization_detail: RefCounted = session.get_organization_detail(taiheng.runtime_id)
	organization_detail.positions[0]["permission_ids"].clear()
	organization_detail.reports.clear()
	var fresh_organization_detail: RefCounted = session.get_organization_detail(taiheng.runtime_id)
	_expect_equal(failures, fresh_organization_detail.positions[0]["permission_ids"].size(), 9, "修改职位权限快照不得回写静态规则。")
	_expect_equal(failures, fresh_organization_detail.reports.size(), 1, "修改报告快照不得回写权威报告。")
	_expect_equal(failures, session.calculate_state_hash(), before_hash, "修改人物决策快照不得改变权威哈希。")


func _find_cell(cells: Array[RefCounted], x: int, y: int) -> RefCounted:
	for cell: RefCounted in cells:
		if cell.x == x and cell.y == y:
			return cell
	return null


func _find_by_definition_id(values: Array[RefCounted], definition_id: StringName) -> RefCounted:
	for value: RefCounted in values:
		if value.definition_id == definition_id:
			return value
	return null


func _assert_runtime_id_sorted(failures: Array[String], values: Array[RefCounted], label: String) -> void:
	for index: int in range(1, values.size()):
		if values[index].runtime_id <= values[index - 1].runtime_id:
			failures.append("%s快照必须按运行ID稳定升序。" % label)
			return


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
