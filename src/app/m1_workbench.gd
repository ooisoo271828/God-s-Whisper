extends Control

const BOOTSTRAP_SEED: int = 271828
const QUICK_SAVE_PATH: String = "user://m2_quicksave.gwsave"
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const SPEED_LEVELS: Array[StringName] = [&"slow", &"normal", &"fast", &"instant"]

@onready var _calendar_summary: Label = %CalendarSummary
@onready var _workbench_margin: MarginContainer = get_node("Margin")
@onready var _seed_input: LineEdit = %SeedInput
@onready var _speed_select: OptionButton = %SpeedSelect
@onready var _control_status: Label = %ControlStatus
@onready var _flow_summary: Label = %FlowSummary
@onready var _next_moment_summary: Label = %NextMomentSummary
@onready var _version_summary: Label = %VersionSummary
@onready var _map_grid: GridContainer = %MapGrid
@onready var _data_tabs: TabContainer = %DataTabs
@onready var _character_list: ItemList = find_child("人物", true, false) as ItemList
@onready var _organization_list: ItemList = find_child("宗门", true, false) as ItemList
@onready var _location_list: ItemList = find_child("地点列表", true, false) as ItemList
@onready var _cell_character_list: ItemList = find_child("格内人物", true, false) as ItemList
@onready var _detail_view: RichTextLabel = %DetailView
@onready var _observation_tabs: TabContainer = %ObservationTabs
@onready var _world_event_months: SpinBox = %WorldEventMonths
@onready var _world_event_view: RichTextLabel = %WorldEventView
@onready var _character_history_label: Label = %CharacterHistoryLabel
@onready var _character_history_months: SpinBox = %CharacterHistoryMonths
@onready var _character_history_view: RichTextLabel = %CharacterHistoryView
@onready var _log_view: RichTextLabel = %LogView
@onready var _month_summary: RichTextLabel = %MonthSummary
@onready var _error_message: Label = %ErrorMessage

var _session: SimulationSession
var _run_controller: RefCounted
var _selected_cell_runtime_id: int = 0
var _selected_runtime_id: int = 0
var _selection_kind: StringName = &"cell"
var _ui_message: String = ""

# M6 玩家循环：神灵安排窗口（动态创建，挂载于 Page 底部）
var _divine_window: PanelContainer
var _divine_mode: OptionButton
var _divine_item: OptionButton
var _divine_cell: OptionButton
var _divine_character: OptionButton
var _drop_section: VBoxContainer
var _wound_section: VBoxContainer
var _divine_submit: Button
var _divine_pending: ItemList
var _divine_window_populated: bool = false


func _ready() -> void:
	_enable_small_window_scrolling()
	_data_tabs.set_tab_title(0, "人物")
	_data_tabs.set_tab_title(1, "宗门")
	_data_tabs.set_tab_title(2, "当前格")
	_observation_tabs.set_tab_title(0, "对象详情")
	_observation_tabs.set_tab_title(1, "世界要闻")
	_observation_tabs.set_tab_title(2, "人物履历")
	for speed_level: StringName in SPEED_LEVELS:
		_speed_select.add_item(String(speed_level))
	_speed_select.select(1)
	_seed_input.text = str(BOOTSTRAP_SEED)
	_initialize_world(BOOTSTRAP_SEED)
	_build_divine_window()


func _enable_small_window_scrolling() -> void:
	var original_parent := _workbench_margin.get_parent()
	var original_index: int = _workbench_margin.get_index()
	var scroll := ScrollContainer.new()
	scroll.name = "WorkbenchScroll"
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	original_parent.add_child(scroll)
	original_parent.move_child(scroll, original_index)
	original_parent.remove_child(_workbench_margin)
	scroll.add_child(_workbench_margin)
	_workbench_margin.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	_workbench_margin.custom_minimum_size = Vector2(940, 600)
	_workbench_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_workbench_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL


func _process(delta: float) -> void:
	if _run_controller != null and _run_controller.update(delta):
		_refresh_all()


func _initialize_world(seed: int) -> void:
	_session = SimulationSession.new()
	var errors: Array[String] = _session.initialize(seed)
	_ui_message = ""
	_selected_cell_runtime_id = 0
	_selected_runtime_id = 0
	_selection_kind = &"cell"
	if not errors.is_empty():
		_ui_message = "初始化失败：%s" % " | ".join(errors)
		push_error(_ui_message)
		_refresh_error_only()
		return
	_seed_input.text = str(seed)
	_run_controller = RUN_CONTROLLER_SCRIPT.new(_session)
	_run_controller.set_display_speed(SPEED_LEVELS[_speed_select.selected])
	_refresh_all()


func _refresh_all() -> void:
	if _session == null or not _session.is_initialized():
		_refresh_error_only()
		return
	var world := _session.get_world_overview()
	var flow: RefCounted = _run_controller.get_flow_snapshot()
	_calendar_summary.text = world.calendar_display
	_flow_summary.text = "月%d · 阶段%d %s · %s" % [flow.month_index, flow.phase_index, flow.phase_id, flow.status]
	_control_status.text = "连续运行 / %s" % flow.display_speed if flow.is_running_continuously else "人工暂停 / %s" % flow.display_speed
	_next_moment_summary.text = "下一步：%s" % _format_next_moment(flow.next_key_moment)
	_version_summary.text = "种子%d · P%s/R%s/D%s · Hash %s" % [
		world.world_seed, world.project_version, world.rules_version, world.data_version,
		world.state_hash.left(12),
	]
	var map_overview: RefCounted = _session.get_map_overview()
	if _selected_cell_runtime_id <= 0 and not map_overview.cells.is_empty():
		_selected_cell_runtime_id = map_overview.cells[0].runtime_id
		_selected_runtime_id = _selected_cell_runtime_id
	_refresh_map(map_overview)
	_refresh_global_lists()
	_refresh_cell_contents()
	_refresh_selected_detail()
	_refresh_active_information_tab()
	_refresh_logs_and_month(flow)
	_refresh_divine_window()
	_error_message.text = _ui_message
	if flow.status == &"error_paused":
		_error_message.text = "流程错误暂停：%s" % flow.last_error_code


func _refresh_map(overview: RefCounted) -> void:
	for child: Node in _map_grid.get_children():
		_map_grid.remove_child(child)
		# A map button can request this refresh from its own `pressed` signal.
		# Direct `free()` is illegal while Godot is still emitting that signal.
		child.queue_free()
	for cell: RefCounted in overview.cells:
		var button := Button.new()
		button.custom_minimum_size = Vector2(48, 34)
		button.toggle_mode = true
		button.button_pressed = cell.runtime_id == _selected_cell_runtime_id
		button.text = "%d,%d  %s\n%s · %d人" % [
			cell.x, cell.y, _abundance_short(cell.abundance),
			_owner_short(cell.owner_organization_name), cell.character_count,
		]
		button.tooltip_text = "%s\n丰度：%s\n归属：%s\n地点：%d，人物：%d" % [
			cell.display_name, cell.abundance,
			"无" if cell.owner_organization_name.is_empty() else cell.owner_organization_name,
			cell.location_count, cell.character_count,
		]
		button.self_modulate = _cell_color(cell.abundance, cell.owner_organization_runtime_id > 0)
		button.add_theme_font_size_override("font_size", 10)
		button.pressed.connect(_on_map_cell_pressed.bind(cell.runtime_id))
		_map_grid.add_child(button)


func _refresh_global_lists() -> void:
	_character_list.clear()
	for character: RefCounted in _session.get_character_summaries():
		var suffix := " ★" if character.is_focus_character else ""
		var index := _character_list.add_item("%s · %s · %s%s" % [
			character.display_name, character.realm_display_name,
			"散修" if character.organization_display_name.is_empty() else character.organization_display_name,
			suffix,
		])
		_character_list.set_item_metadata(index, character.runtime_id)
	_organization_list.clear()
	for organization: RefCounted in _session.get_organization_summaries():
		var index := _organization_list.add_item("%s · %d人 · %d格" % [
			organization.display_name, organization.member_count, organization.territory_count,
		])
		_organization_list.set_item_metadata(index, organization.runtime_id)
	if _selection_kind == &"character":
		_select_item_by_metadata(_character_list, _selected_runtime_id)
	elif _selection_kind == &"organization":
		_select_item_by_metadata(_organization_list, _selected_runtime_id)


func _refresh_cell_contents() -> void:
	_location_list.clear()
	_cell_character_list.clear()
	var detail: RefCounted = _session.get_map_cell_detail(_selected_cell_runtime_id)
	if detail == null:
		return
	for location: Dictionary in detail.locations:
		var index := _location_list.add_item("%s · %s" % [location["display_name"], location["location_type"]])
		_location_list.set_item_metadata(index, int(location["runtime_id"]))
	for character: Dictionary in detail.characters:
		var index := _cell_character_list.add_item("%s · %s" % [character["display_name"], character["realm_definition_id"]])
		_cell_character_list.set_item_metadata(index, int(character["runtime_id"]))
	if _selection_kind == &"location":
		_select_item_by_metadata(_location_list, _selected_runtime_id)
	elif _selection_kind == &"character":
		_select_item_by_metadata(_cell_character_list, _selected_runtime_id)


func _refresh_selected_detail() -> void:
	match _selection_kind:
		&"location":
			_show_location_detail(_selected_runtime_id)
		&"character":
			_show_character_detail(_selected_runtime_id)
		&"organization":
			_show_organization_detail(_selected_runtime_id)
		_:
			_show_cell_detail(_selected_cell_runtime_id)


func _show_cell_detail(runtime_id: int) -> void:
	var detail: RefCounted = _session.get_map_cell_detail(runtime_id)
	if detail == null:
		_detail_view.text = "未找到地图格。"
		return
	var cell: RefCounted = detail.summary
	var location_lines := PackedStringArray()
	for location: Dictionary in detail.locations:
		location_lines.append("• %s（%s）" % [location["display_name"], location["location_type"]])
	var character_lines := PackedStringArray()
	for character: Dictionary in detail.characters:
		character_lines.append("• %s · %s" % [character["display_name"], character["realm_definition_id"]])
	_detail_view.text = "[font_size=20][b]%s[/b][/font_size]\n\n坐标：(%d,%d)\n丰度：%s\n归属：%s\n宗门基地：%s\n地点数：%d\n人物数：%d\n关联路线：%d\n\n[b]地点[/b]\n%s\n\n[b]人物[/b]\n%s" % [
		cell.display_name, cell.x, cell.y, cell.abundance,
		"无" if cell.owner_organization_name.is_empty() else cell.owner_organization_name,
		"是" if cell.has_organization_base else "否",
		cell.location_count, cell.character_count, detail.routes.size(),
		"无" if location_lines.is_empty() else "\n".join(location_lines),
		"无" if character_lines.is_empty() else "\n".join(character_lines),
	]


func _show_location_detail(runtime_id: int) -> void:
	var detail: RefCounted = _session.get_location_detail(runtime_id)
	if detail == null:
		_detail_view.text = "未找到地点。"
		return
	var route_lines := PackedStringArray()
	for route: Dictionary in detail.adjacent_routes:
		route_lines.append("• → %s · 距离%d" % [route["other_location_display_name"], route["distance"]])
	var character_lines := PackedStringArray()
	for character: Dictionary in detail.characters:
		character_lines.append("• %s · %s" % [character["display_name"], character["realm_definition_id"]])
	var tags := PackedStringArray()
	for tag: StringName in detail.content_tags:
		tags.append(String(tag))
	var item_lines := PackedStringArray()
	for item: Dictionary in detail.dropped_items:
		item_lines.append("• %s ×%d（#%d）" % [item["display_name"], item["quantity"], item["runtime_id"]])
	var storage_lines := PackedStringArray()
	if detail.is_storage_location:
		storage_lines.append("[color=#aaddaa]■ 本地仓储（格子丰度：%s）[/color]" % detail.cell_abundance)
		var rice_line := "  仙稻余数：%d" % detail.immortal_rice_remainder
		storage_lines.append(rice_line)
		var qi_line := "  仙炁余数：%d" % detail.immortal_qi_remainder
		storage_lines.append(qi_line)
		var progress_line := "  物品产出进度：%d Tick" % detail.item_production_progress_ticks
		storage_lines.append(progress_line)
		storage_lines.append("  最后结算：SimTick %d" % detail.production_last_settled_sim_tick)
		if not detail.storage_items.is_empty():
			storage_lines.append("  [b]库存物品：[/b]")
			for s_item: Dictionary in detail.storage_items:
				var claimant := ""
				if int(s_item.get("claimant_runtime_id", 0)) > 0:
					claimant = " [归属%s#%d]" % [s_item.get("claimant_kind", "?"), s_item.get("claimant_runtime_id", 0)]
				storage_lines.append("  • %s ×%d（#%d）%s" % [s_item["display_name"], s_item["quantity"], s_item["runtime_id"], claimant])
		else:
			storage_lines.append("  [i]库存为空[/i]")
	_detail_view.text = "[font_size=20][b]%s[/b][/font_size]\n\n类型：%s\n所属格：%s\n主要地点：%s\n内容标签：%s\n\n[b]相邻路线[/b]\n%s\n\n[b]当前人物[/b]\n%s\n\n[b]地点物品/掉落[/b]\n%s\n\n%s" % [
		detail.display_name, detail.location_type, detail.cell_display_name,
		"是" if detail.is_primary else "否", "无" if tags.is_empty() else "、".join(tags),
		"无" if route_lines.is_empty() else "\n".join(route_lines),
		"无" if character_lines.is_empty() else "\n".join(character_lines),
		"无" if item_lines.is_empty() else "\n".join(item_lines),
		"\n".join(storage_lines),
	]


func _show_character_detail(runtime_id: int) -> void:
	var detail: RefCounted = _session.get_character_detail(runtime_id)
	if detail == null:
		_detail_view.text = "未找到人物。"
		return
	var character: RefCounted = detail.summary
	var personality: Dictionary = detail.personality_effective
	var goal_lines := PackedStringArray()
	for goal: Dictionary in detail.long_term_goals:
		goal_lines.append("• [%s] %s · 与主轴%s" % [
			_goal_status_display(StringName(goal["status"])), goal["display_name"],
			_axis_relationship_display(StringName(goal["axis_relationship"])),
		])
	var active_issue_lines := PackedStringArray()
	var historical_issue_occurrences: Dictionary = {}
	for issue: Dictionary in detail.issues:
		var issue_status := StringName(issue["status"])
		if issue_status in [&"new", &"in_progress", &"deferred"]:
			var selected_marker := "▶ " if int(issue["runtime_id"]) == detail.selected_issue_runtime_id else "• "
			active_issue_lines.append("%s#%d [%s/%s] %s · 修订%d · 出现%d次\n  来源：%s#%d · 首见%s · 期限%s · 依据%s" % [
				selected_marker, issue["runtime_id"], _issue_priority_display(StringName(issue["priority_tier"])),
				_issue_status_display(issue_status), issue["display_name"], issue["revision"], issue["occurrence_count"],
				issue["source_kind"], issue["source_runtime_id"], issue["first_seen_calendar_display"],
				issue["deadline_calendar_display"], JSON.stringify(issue["evidence"]),
			])
		else:
			var history_key := String(issue["display_name"])
			historical_issue_occurrences[history_key] = int(historical_issue_occurrences.get(history_key, 0)) + int(issue["occurrence_count"])
	var historical_issue_lines := PackedStringArray()
	var historical_issue_names: Array = historical_issue_occurrences.keys()
	historical_issue_names.sort()
	for issue_name: Variant in historical_issue_names:
		historical_issue_lines.append("• %s：累计%d次" % [issue_name, historical_issue_occurrences[issue_name]])
	var step_lines := PackedStringArray()
	for step: Dictionary in detail.rolling_plan_steps:
		if StringName(step["status"]) == &"cancelled" or StringName(step["status"]) == &"completed":
			continue
		step_lines.append("• #%d [%s] %s" % [step["runtime_id"], step["status"], _plan_step_kind_display(StringName(step["step_kind"]))])
	var candidate_lines := PackedStringArray()
	for candidate: Dictionary in detail.last_strategy_planning.get("candidates", []):
		var factors: Dictionary = candidate["score_factors"]
		# 新内核（Pkg-0）：score = W_need(slot)×curve(gap)×人格域调制 + 正交惩罚；旧 base_score/continuity 已废。
		candidate_lines.append("• %s：%d（槽%s 缺口%.3f 需求%.3f 曲线%.3f 域调制%.3f 厌倦%+d 社交受挫%+d）" % [
			candidate["display_name"], candidate["score"], factors.get("slot", "-"), factors.get("gap", 0.0),
			factors.get("need", 0.0), factors.get("curve", 0.0), factors.get("domain_mod", 1.0),
			factors.get("satiation_penalty", 0), factors.get("social_frustration_penalty", 0),
		])
	var rejected_candidate_lines := PackedStringArray()
	for candidate: Dictionary in detail.last_strategy_planning.get("rejected_candidates", []):
		rejected_candidate_lines.append("• %s：%s" % [candidate.get("display_name", candidate.get("strategy_id", "-")), _strategy_rejection_display(StringName(candidate.get("reason_code", "")))])
	var active_commitment := "无"
	for commitment: Dictionary in detail.commitments:
		if StringName(commitment["status"]) == &"active":
			active_commitment = "#%d 前台时间预留 %d SimTick（%s → %s）" % [
				commitment["runtime_id"], commitment["reserved_amount"],
				commitment["period_start_calendar_display"], commitment["period_end_calendar_display"],
			]
			break
	var organization_task_commitment_lines := PackedStringArray()
	for task_commitment: Dictionary in detail.organization_task_commitments:
		organization_task_commitment_lines.append("• #%d 任务#%d · 回应%s · 立场%s · 阶段%s · %s" % [
			task_commitment["runtime_id"], task_commitment["organization_task_runtime_id"], task_commitment["response"],
			task_commitment["execution_stance"], task_commitment["stage"], task_commitment["status"],
		])
	var foreground_job_text := "尚未创建"
	if not detail.foreground_job.is_empty():
		var job_progress_percent: float = 100.0 * int(detail.foreground_job["progress"]) / maxi(1, int(detail.foreground_job["workload"]))
		foreground_job_text = "#%d %s [%s] %d/%d（%.1f%%）· 速度%d · 中断%s · 预计%s（SimTick %d）" % [
			detail.foreground_job["runtime_id"], _job_type_display(StringName(detail.foreground_job["job_type"])),
			detail.foreground_job["status"], detail.foreground_job["progress"], detail.foreground_job["workload"],
			job_progress_percent, detail.foreground_job["effective_speed"],
			_interrupt_policy_display(StringName(detail.foreground_job["interrupt_policy"])),
			detail.foreground_job["expected_completion_calendar_display"], detail.foreground_job["expected_completion_sim_tick"],
		]
		if bool(detail.foreground_job.get("is_fallback", false)):
			foreground_job_text += " · 保底原因：%s" % detail.foreground_job.get("fallback_reason_code", "-")
	var item_lines := PackedStringArray()
	for item: Dictionary in detail.owned_items:
		item_lines.append("• %s ×%d（#%d）" % [item["display_name"], item["quantity"], item["runtime_id"]])
	var challenge_text := "尚未尝试"
	if not detail.last_wilderness_challenge.is_empty():
		var audit: Dictionary = detail.last_wilderness_challenge.get("resolution_audit", {})
		challenge_text = "%s · %s\n输入：健康%d、伤势%d、风险%d、聚合战力%d、难度%d\n随机：抽取前%d、原始点数%s、抽取后%d\n后果：健康%d、伤势%d、产出%s、掉落%s" % [
			_wilderness_result_display(StringName(detail.last_wilderness_challenge.get("result_code", ""))),
			detail.last_wilderness_challenge.get("challenge_definition_id", "-"),
			audit.get("input_health", 0), audit.get("input_injury_severity", 0), audit.get("risk_taking", 0),
			audit.get("power", 0), audit.get("difficulty", 0), audit.get("draw_count_before", 0),
			"未抽取" if int(audit.get("raw_roll", -1)) < 0 else str(audit.get("raw_roll")),
			audit.get("draw_count_after", 0), audit.get("output_health", 0), audit.get("output_injury_severity", 0),
			str(audit.get("created_item_runtime_ids", [])), str(audit.get("dropped_item_runtime_ids", [])),
		]
	var recent_outcome_text := "尚无已结束行动"
	if not detail.most_recent_terminal_job.is_empty():
		var recent: Dictionary = detail.most_recent_terminal_job
		recent_outcome_text = "#%d %s [%s] · 结果%s · 中断原因%s · 创建于%s" % [
			recent["runtime_id"], _job_type_display(StringName(recent["job_type"])), recent["status"],
			recent.get("result_code", "无"), recent.get("interrupt_reason_code", "无"), recent["created_calendar_display"],
		]
	_detail_view.text = "[font_size=20][b]%s[/b]%s[/font_size]\n\n生命状态：%s · 健康%d · 伤势%d\n年龄：%d岁\n出生：第%d年%s%d月%d日\n境界：%s · 修炼进度%d/10000 · 累计修炼%d SimTick\n基础资源：%d/%d · 累计获取%d\n社交%d · 信息%d · 日常%d · 保底%d · 最近结果%s\n道途：%s\n位置：%s / %s\n宗门：%s\n\n[b]有效人格（0—100）[/b]\n风险%d · 野心%d · 即时偏好%d\n守诺%d · 伤害容忍%d · 猜疑%d\n\n[b]人生主轴[/b]\n%s\n下次完整审视：第%d年 / 月序%d\n\n[b]长期目标（%d/5）[/b]\n%s\n\n[b]有限认知[/b]\n人物%d · 格子%d · 地点%d · 路线%d · 宗门%d\n定向关系：%d\n\n[b]当前规划[/b]\n瓶颈：%s\n策略：%s\n滚动步骤：\n%s\n承诺/预留：%s\n前台 Job：%s" % [
		character.display_name, " ★重点" if character.is_focus_character else "",
		character.life_state, detail.health, detail.injury_severity, detail.age_years, detail.birth_year_offset,
		"闰" if detail.birth_is_leap_month else "", detail.birth_lunar_month, detail.birth_lunar_day,
		character.realm_display_name, detail.cultivation_progress_to_next_realm, detail.total_training_sim_ticks,
		detail.basic_resource_units, detail.target_resource_units, detail.total_resource_units_gathered,
		detail.social_interaction_count, detail.information_action_count, detail.routine_action_count,
		detail.fallback_action_count, detail.last_livelihood_result_code, character.path_display_name,
		detail.cell_display_name, character.location_display_name,
		"散修" if character.organization_display_name.is_empty() else character.organization_display_name,
		personality["risk_taking"], personality["ambition"], personality["time_preference"],
		personality["promise_keeping"], personality["harm_attitude"], personality["suspicion"],
		detail.life_axis_display_name, detail.next_life_review_year_index, detail.next_life_review_month_sequence,
		detail.long_term_goals.size(), "无" if goal_lines.is_empty() else "\n".join(goal_lines),
		detail.known_character_runtime_ids.size(), detail.known_cell_runtime_ids.size(),
		detail.known_location_runtime_ids.size(), detail.known_route_runtime_ids.size(),
		detail.known_organization_runtime_ids.size(), detail.relationship_count,
		"尚未识别" if detail.current_bottleneck_definition_id.is_empty() else detail.current_bottleneck_display_name,
		"尚未选择" if detail.current_strategy_definition_id.is_empty() else "%s（#%d）" % [detail.current_strategy_display_name, detail.current_strategy_runtime_id],
		"无" if step_lines.is_empty() else "\n".join(step_lines), active_commitment,
		foreground_job_text,
	]
	_detail_view.text += "\n修炼小阶段：%d · 个人仙稻%d · 个人仙炁%d · 剩余寿元%d SimTick\n已掌握卷章：%d · 突破尝试%d · 最近突破%s" % [
		detail.substage_index, detail.immortal_rice_units, detail.immortal_qi_units,
		detail.remaining_lifespan_sim_ticks, detail.mastered_chapter_ids.size(),
		detail.breakthrough_attempt_count, "尚无" if detail.last_breakthrough_result_code.is_empty() else detail.last_breakthrough_result_code,
	]
	var stage_blocker_names := {
		&"no_next_realm": "当前道途暂无后续境界",
		&"current_stage_book_ready_to_study": "眼前有缺失功法书可研读",
		&"current_stage_book_at_base": "宗门基地有缺失功法书，可规划返程",
		&"current_stage_book_unavailable": "暂无可访问的缺失功法书",
		&"substage_not_late": "尚未修至本境界后期",
		&"realm_progress_insufficient": "修为积累不足",
		&"breakthrough_core_missing": "缺少大境界突破核心",
		&"health_insufficient": "健康不足",
		&"breakthrough_ready": "已具备突破条件，仍可继续研读",
	}
	if detail.stage_book_target_realm_id.is_empty():
		_detail_view.text += "\n当前阶段书库：无后续突破池 · %s" % String(stage_blocker_names.get(detail.stage_book_blocker_code, detail.stage_book_blocker_code))
	else:
		_detail_view.text += "\n当前阶段书库：已掌握%d/%d（池共%d）· 目标%s · 缺失%d · %s" % [
			detail.stage_book_mastered_count, detail.stage_book_required_count, detail.stage_book_pool_total,
			detail.stage_book_target_realm_display_name, detail.stage_book_missing_chapter_ids.size(),
			String(stage_blocker_names.get(detail.stage_book_blocker_code, detail.stage_book_blocker_code)),
		]
	if detail.assigned_inheritance_item_runtime_id > 0:
		_detail_view.text += "\n传承分配：实体书#%d · 卷章%s · SimTick %d（仍需合法接触并研读）" % [detail.assigned_inheritance_item_runtime_id, detail.assigned_inheritance_chapter_id, detail.inheritance_assigned_sim_tick]
	if character.life_state == &"dead":
		_detail_view.text += "\n死亡结算：第%d SimTick · 原因%s · 遗产%s" % [detail.died_sim_tick, detail.death_cause_code, "已结算" if detail.estate_settled else "未结算"]
	if not detail.progression_history.is_empty():
		var hist_lines := PackedStringArray()
		for entry: Dictionary in detail.progression_history:
			var entry_type := StringName(entry.get("type", ""))
			if entry_type == &"breakthrough":
				hist_lines.append("• 突破至%s · 结果%s · SimTick %d" % [
					entry.get("target_realm", "?"), entry.get("result", "?"), entry.get("sim_tick", 0),
				])
			elif entry_type == &"realm_change":
				hist_lines.append("• 迁入%s · SimTick %d" % [entry.get("realm", "?"), entry.get("sim_tick", 0)])
			elif entry_type == &"death":
				hist_lines.append("• 死亡 · 原因%s · SimTick %d" % [entry.get("cause", "?"), entry.get("sim_tick", 0)])
		if not hist_lines.is_empty():
			_detail_view.text += "\n\n[b]突破/境界历程[/b]\n%s" % "\n".join(hist_lines)
	_detail_view.text += "\n\n[b]当前活跃议题（%d）[/b]\n%s\n\n[b]历史议题（折叠汇总）[/b]\n%s\n\n[b]本月规划判定[/b]\n深度：%s\n月份：%s\n重规划压力：%d\n理由：%s\n\n[b]合法策略候选[/b]\n%s\n\n[b]被拒策略候选[/b]\n%s" % [
		active_issue_lines.size(), "无" if active_issue_lines.is_empty() else "\n".join(active_issue_lines),
		"无" if historical_issue_lines.is_empty() else "\n".join(historical_issue_lines),
		_planning_depth_display(detail.last_planning_depth),
		"尚未执行" if detail.last_planning_month_index < 0 else "#%d" % detail.last_planning_month_index,
		detail.replanning_pressure,
		detail.last_decision_explanation.get("depth_reason_code", "尚无"),
		"尚无" if candidate_lines.is_empty() else "\n".join(candidate_lines),
		"无" if rejected_candidate_lines.is_empty() else "\n".join(rejected_candidate_lines),
	]
	_detail_view.text += "\n\n[b]最近行动结果[/b]\n%s\n\n[b]持有物品（%d）[/b]\n%s\n\n[b]最近野外挑战[/b]\n%s" % [
		recent_outcome_text, detail.owned_items.size(), "无" if item_lines.is_empty() else "\n".join(item_lines), challenge_text,
	]
	_detail_view.text += "\n\n[b]宗门任务承诺[/b]\n%s" % ("无" if organization_task_commitment_lines.is_empty() else "\n".join(organization_task_commitment_lines))


func _wilderness_result_display(result_code: StringName) -> String:
	match result_code:
		&"challenge_victory": return "胜利"
		&"challenge_retreated": return "主动撤退"
		&"challenge_failed_injured": return "失败受伤"
		&"challenge_failed_dead": return "失败死亡"
	return String(result_code)


func _goal_status_display(status: StringName) -> String:
	match status:
		&"primary_active": return "主要活跃"
		&"secondary_active": return "次要活跃"
		&"waiting": return "等待"
		&"paused": return "暂停"
		&"observing": return "观察"
		&"completed": return "完成"
		&"failed": return "失败"
		&"abandoned": return "放弃"
	return String(status)


func _issue_priority_display(priority: StringName) -> String:
	match priority:
		&"emergency": return "紧急"
		&"critical_timed": return "关键时限"
		&"planned": return "计划"
		&"free": return "自由"
	return String(priority)


func _issue_status_display(status: StringName) -> String:
	match status:
		&"new": return "新建"
		&"in_progress": return "处理中"
		&"deferred": return "推迟"
		&"resolved": return "已解决"
		&"invalid": return "失效"
		&"expired": return "过期"
	return String(status)


func _planning_depth_display(depth: StringName) -> String:
	match depth:
		&"continue_existing": return "延续既有计划"
		&"local_repair": return "局部修补"
		&"deep_replan": return "深度重规划"
	return String(depth)


func _plan_step_kind_display(step_kind: StringName) -> String:
	match step_kind:
		&"cultivate": return "推进修炼"
		&"recover": return "治疗伤势"
		&"mentor": return "培养后辈"
		&"organization_support": return "承担宗门事务"
		&"move_explore": return "探索未知地点"
		&"move_resource": return "前往资源地点"
		&"gather_resource": return "获取基础资源"
		&"maintain": return "维护稳定生活"
		&"study": return "整理与求证知识"
		&"attempt_challenge": return "尝试野外挑战"
	return String(step_kind)


func _job_type_display(job_type: StringName) -> String:
	match job_type:
		&"cultivate": return "修炼"
		&"move": return "移动"
		&"recover": return "恢复"
		&"gather_resource": return "资源获取"
		&"socialize": return "基础社交"
		&"information": return "信息整理"
		&"routine": return "日常行为"
		&"wilderness_challenge": return "野外挑战"
	return String(job_type)


func _interrupt_policy_display(policy: StringName) -> String:
	match policy:
		&"immediate": return "立即"
		&"checkpoint": return "检查点"
		&"locked": return "锁定"
	return String(policy)


func _strategy_rejection_display(reason_code: StringName) -> String:
	match reason_code:
		&"unsupported_plan_step_kind": return "当前阶段不支持该行动步骤"
		&"organization_membership_required": return "需要宗门成员身份"
	return String(reason_code)


func _axis_relationship_display(relationship: StringName) -> String:
	match relationship:
		&"supports": return "支持"
		&"independent": return "独立"
		&"conflicts": return "冲突"
	return String(relationship)


func _show_organization_detail(runtime_id: int) -> void:
	var detail: RefCounted = _session.get_organization_detail(runtime_id)
	if detail == null:
		_detail_view.text = "未找到宗门。"
		return
	var organization: RefCounted = detail.summary
	var member_lines := PackedStringArray()
	for member: Dictionary in detail.members:
		member_lines.append("• %s" % member["display_name"])
	var territory_lines := PackedStringArray()
	for cell: Dictionary in detail.territory_cells:
		territory_lines.append("• (%d,%d) %s · %s" % [cell["x"], cell["y"], cell["display_name"], cell["abundance"]])
	var position_lines := PackedStringArray()
	for position: Dictionary in detail.positions:
		position_lines.append("• %s：%s · %s\n  权限：%s · 管理支持%d" % [
			position["display_name"], position["holder_display_name"], position["status"],
			"、".join(position["permission_ids"]), position["management_support"],
		])
	var report_lines := PackedStringArray()
	for report: Dictionary in detail.reports:
		report_lines.append("• %s · %s → %s\n  %s · 送达Tick %d · 过期Tick %d" % [
			report["domain_id"], report["reporter_display_name"], report["recipient_position_display_name"],
			report["fact_summary_code"], report["delivered_sim_tick"], report["expires_sim_tick"],
		])
	var issue_lines := PackedStringArray()
	for issue: Dictionary in detail.issues:
		var source_report_labels := PackedStringArray()
		for source_report: Dictionary in issue["source_reports"]:
			source_report_labels.append("#%d %s" % [source_report["runtime_id"], source_report["fact_summary_code"]])
		issue_lines.append("• %s · %s · %s\n  主题 %s#%d · 候选%d\n  来源报告：%s\n  原因：%s" % [
			issue["domain_id"], issue["issue_type_id"], issue["priority_tier"],
			issue["subject_kind"], issue["subject_runtime_id"], issue["eligible_candidates"].size(),
			"无" if source_report_labels.is_empty() else "、".join(source_report_labels),
			issue["manager_explanation"].get("reason_code", ""),
		])
	var affair_lines := PackedStringArray()
	var unsupported_affair_names := PackedStringArray()
	for review: Dictionary in detail.affair_domain_reviews:
		if review["rejection_reasons"].has("no_supported_trigger"):
			unsupported_affair_names.append(String(review["display_name"]))
			continue
		affair_lines.append("• %s：候选%d；拒绝原因 %s" % [
			review["display_name"], review["candidate_count"],
			"无" if review["rejection_reasons"].is_empty() else "、".join(review["rejection_reasons"]),
		])
	if not unsupported_affair_names.is_empty():
		affair_lines.append("• 尚未启用领域（%d）：%s；当前不会逐月生成伪候选。" % [unsupported_affair_names.size(), "、".join(unsupported_affair_names)])
	var decision_lines := PackedStringArray()
	for decision: Dictionary in detail.decisions:
		decision_lines.append("• #%d %s · %s\n  批准者 %s · 预算%d · 管理Job #%d %s\n  权限：%s · 来源议题 #%d" % [
			decision["runtime_id"], decision["candidate_id"], decision["status"], decision["approver_display_name"],
			decision["budget_amount"], decision["management_job_runtime_id"], decision["management_job_status"],
			"、".join(decision["permission_basis_ids"]), decision["source_issue_runtime_id"],
		])
	var reservation_lines := PackedStringArray()
	for reservation: Dictionary in detail.reservations:
		reservation_lines.append("• #%d %s · %s · %s#%d · 数量%d" % [
			reservation["runtime_id"], reservation["reservation_kind"], reservation["status"],
			reservation["subject_kind"], reservation["subject_runtime_id"], reservation["amount"],
		])
	var active_task_lines := PackedStringArray()
	for task: Dictionary in detail.active_tasks:
		active_task_lines.append(_format_organization_task_chain(task))
	var historical_task_lines := PackedStringArray()
	for task: Dictionary in detail.historical_tasks:
		historical_task_lines.append(_format_organization_task_chain(task))
	var account_lines := PackedStringArray()
	for entry: Dictionary in detail.task_account_entries:
		account_lines.append("• 账目#%d · %s %+d · 人物#%d · 任务#%d · 评价#%d" % [
			entry["runtime_id"], entry["account_kind"], entry["amount"], entry["character_runtime_id"],
			entry["task_runtime_id"], entry["evaluation_runtime_id"],
		])
	var quota_display := "无"
	if not detail.task_quota_usage.is_empty() or not detail.task_quota_capacity.is_empty():
		var quota_parts := PackedStringArray()
		for tier: String in ["low", "medium", "high"]:
			var used: int = int(detail.task_quota_usage.get(tier, 0))
			var cap: int = int(detail.task_quota_capacity.get(tier, 0))
			quota_parts.append("%s %d/%d" % [tier, used, cap])
		quota_display = "、".join(quota_parts)
		if not String(detail.task_quota_quarter_key).is_empty():
			quota_display += "（%s）" % detail.task_quota_quarter_key
	_detail_view.text = "[font_size=20][b]%s[/b][/font_size]\n\n管理者：%s\n基地：%s\n成员数：%d\n领地数：%d\n职位数：%d\n有效报告：%d\n活动议题：%d\n开放决议：%d\n阻塞预留：%d\n开放任务：%d\n任务配额：%s\n资源：%s\n\n[b]职位与权限[/b]\n%s\n\n[b]有效报告[/b]\n%s\n\n[b]宗门议题[/b]\n%s\n\n[b]事务能力与当前审查[/b]\n%s\n\n[b]决议[/b]\n%s\n\n[b]预留[/b]\n%s\n\n[b]活动任务与因果链[/b]\n%s\n\n[b]历史任务与因果链[/b]\n%s\n\n[b]功绩 / 贡献账目[/b]\n余额：功绩%s · 贡献%s\n%s\n\n[b]成员[/b]\n%s\n\n[b]领地[/b]\n%s" % [
		organization.display_name, organization.manager_display_name,
		organization.base_location_display_name, organization.member_count,
		organization.territory_count, organization.position_count, detail.readable_report_count, organization.active_issue_count,
		organization.open_decision_count, organization.blocking_reservation_count, organization.open_task_count,
		quota_display,
		_format_organization_resources(detail.resources),
		"无" if position_lines.is_empty() else "\n".join(position_lines),
		"无" if report_lines.is_empty() else "\n".join(report_lines),
		"无" if issue_lines.is_empty() else "\n".join(issue_lines),
		"无" if affair_lines.is_empty() else "\n".join(affair_lines),
		"无" if decision_lines.is_empty() else "\n".join(decision_lines),
		"无" if reservation_lines.is_empty() else "\n".join(reservation_lines),
		"无" if active_task_lines.is_empty() else "\n\n".join(active_task_lines),
		"无" if historical_task_lines.is_empty() else "\n\n".join(historical_task_lines),
		JSON.stringify(detail.merit_value_by_character), JSON.stringify(detail.contribution_points_by_character),
		"无" if account_lines.is_empty() else "\n".join(account_lines),
		"无" if member_lines.is_empty() else "\n".join(member_lines),
		"无" if territory_lines.is_empty() else "\n".join(territory_lines),
	]
	var wage_lines := _recent_wage_lines(runtime_id)
	_detail_view.text += "\n\n[b]最近五年补员审查[/b]\n%s" % ("尚无" if detail.last_recruitment_review.is_empty() else JSON.stringify(detail.last_recruitment_review, "  "))
	_detail_view.text += "\n\n[b]近期工资结算（最新在前）[/b]\n%s" % ("尚无结算" if wage_lines.is_empty() else "\n".join(wage_lines))


func _format_organization_task_chain(task: Dictionary) -> String:
	var chain: Dictionary = task.get("causal_chain", {})
	var source_report_labels := PackedStringArray()
	for report: Dictionary in chain.get("source_reports", []):
		source_report_labels.append("报告#%d/%s" % [report.get("runtime_id", 0), report.get("fact_summary_code", "")])
	var source_issue: Dictionary = chain.get("source_issue", {})
	var source_decision: Dictionary = chain.get("source_decision", {})
	var reservation_labels := PackedStringArray()
	for reservation: Dictionary in chain.get("reservations", []):
		reservation_labels.append("#%d %s/%s" % [reservation.get("runtime_id", 0), reservation.get("reservation_kind", ""), reservation.get("status", "")])
	var commitment: Dictionary = chain.get("commitment", {})
	var performer := "尚无人承诺"
	if not commitment.is_empty():
		performer = "[url=character:%d]%s[/url] · 回应%s · 立场%s · 承诺%s/%s" % [
			commitment.get("character_runtime_id", 0), commitment.get("character_display_name", "人物"),
			commitment.get("response", ""), commitment.get("execution_stance", ""),
			commitment.get("stage", ""), commitment.get("status", ""),
		]
	var job_labels := PackedStringArray()
	for job: Dictionary in chain.get("execution_jobs", []):
		var route_text := ""
		if int(job.get("origin_location_runtime_id", 0)) > 0 or int(job.get("target_location_runtime_id", 0)) > 0:
			route_text = " %s→%s" % [job.get("origin_location_display_name", ""), job.get("target_location_display_name", "")]
		job_labels.append("Job#%d %s/%s%s/%s" % [job.get("runtime_id", 0), job.get("job_type", ""), job.get("status", ""), route_text, job.get("result_code", "")])
	var item: Dictionary = chain.get("target_item", {})
	var item_position := "未知"
	if int(item.get("owner_character_runtime_id", 0)) > 0:
		item_position = "由[url=character:%d]%s[/url]持有" % [item.get("owner_character_runtime_id", 0), item.get("owner_display_name", "人物")]
	elif int(item.get("location_runtime_id", 0)) > 0:
		item_position = "位于[url=location:%d]%s[/url]" % [item.get("location_runtime_id", 0), item.get("location_display_name", "地点")]
	var outcome: Dictionary = chain.get("outcome_evaluation", {})
	var responsibility: Dictionary = chain.get("responsibility_evaluation", {})
	var evaluation_text := "尚未评价" if outcome.is_empty() else "成果#%d %s；责任#%d %s" % [
		outcome.get("evaluation_runtime_id", 0), outcome.get("result_code", ""),
		responsibility.get("evaluation_runtime_id", 0), responsibility.get("result_code", ""),
	]
	var account_labels := PackedStringArray()
	for entry: Dictionary in chain.get("account_entries", []):
		account_labels.append("#%d %s %+d" % [entry.get("runtime_id", 0), entry.get("account_kind", ""), entry.get("amount", 0)])
	return "• [b]任务#%d[/b] %s · %s · %s\n  因果：[color=#9cc5ff]%s → 议题#%d/%s → 决议#%d/%s → 任务[/color]\n  预留：%s\n  执行：%s\n  路线：[url=location:%d]%s[/url] → [url=location:%d]%s[/url]\n  物品：#%d %s，%s\n  Job：%s\n  评价：%s\n  账目：%s" % [
		task.get("runtime_id", 0), task.get("task_type", ""), task.get("publication_mode", ""), task.get("status", ""),
		"无报告" if source_report_labels.is_empty() else "、".join(source_report_labels), source_issue.get("runtime_id", 0), source_issue.get("status", ""),
		source_decision.get("runtime_id", 0), source_decision.get("status", ""),
		"无" if reservation_labels.is_empty() else "、".join(reservation_labels), performer,
		task.get("source_location_runtime_id", 0), task.get("source_location_display_name", "来源地点"),
		task.get("target_location_runtime_id", 0), task.get("target_location_display_name", "目标地点"),
		task.get("target_item_runtime_id", 0), item.get("display_name", "目标物品"), item_position,
		"无" if job_labels.is_empty() else "；".join(job_labels), evaluation_text,
		"无" if account_labels.is_empty() else "；".join(account_labels),
	]


func _format_organization_resources(resources: Dictionary) -> String:
	var parts := PackedStringArray()
	var rice := int(resources.get("immortal_rice_units", 0))
	var qi := int(resources.get("immortal_qi_units", 0))
	var budget := int(resources.get("management_budget_units", 0))
	var deferred := int(resources.get("deferred_wage_rice", 0))
	var deferred_task := int(resources.get("deferred_task_reward_rice", 0))
	if budget > 0:
		parts.append("管理预算%d" % budget)
	parts.append("仙稻池%d" % rice)
	if qi > 0:
		parts.append("仙炁%d" % qi)
	if deferred > 0:
		parts.append("欠薪%d" % deferred)
	if deferred_task > 0:
		parts.append("任务欠账%d" % deferred_task)
	return "、".join(parts)


## 批次3 / 3B：该宗门近期工资结算明细（只读，扫描事件存储的最近窗口）。
func _recent_wage_lines(organization_runtime_id: int) -> PackedStringArray:
	var result := PackedStringArray()
	var world: Variant = _session.get_world_state_reference()
	if world == null or world.event_store == null:
		return result
	var collected: Array[Dictionary] = []
	for raw_event: Variant in world.event_store.get_recent_events(400):
		var event_type := StringName(raw_event.event_type)
		if event_type != &"organization_wage_paid" and event_type != &"organization_wage_deferred":
			continue
		var payload: Dictionary = raw_event.structured_payload
		if int(payload.get("organization_runtime_id", 0)) != organization_runtime_id:
			continue
		var character_runtime_id := int(payload.get("character_runtime_id", 0))
		if event_type == &"organization_wage_paid":
			collected.append({
				"tick": int(raw_event.world_tick),
				"text": "Tick %d · 人物#%d 领 %d 仙稻（%s）" % [
					int(raw_event.world_tick), character_runtime_id, int(payload.get("paid_rice", 0)), payload.get("tier", "?")],
			})
		else:
			collected.append({
				"tick": int(raw_event.world_tick),
				"text": "Tick %d · 人物#%d 欠薪 %d/%d" % [
					int(raw_event.world_tick), character_runtime_id, int(payload.get("owed_rice", 0)), int(payload.get("full_rice", 0))],
			})
	var recent: Array = collected.slice(-8)
	recent.reverse()
	for entry: Dictionary in recent:
		result.append("• %s" % entry["text"])
	return result


func _refresh_logs_and_month(flow: RefCounted) -> void:
	_log_view.text = "\n".join(_session.get_formatted_event_log(32))
	if flow.month_index <= 0:
		_month_summary.text = "[b]月份摘要[/b]\n尚未完成月份。"
		return
	var summary: RefCounted = _session.get_month_summary(flow.month_index - 1)
	var phase_lines := PackedStringArray()
	for phase: Dictionary in summary.phase_results:
		phase_lines.append("• %d %s：%s" % [phase["phase_index"], phase["phase_id"], phase["status"]])
	_month_summary.text = "[b]月份#%d：%s[/b]\nSimTick %d → %d\n事件：%d，错误：%d\n%s" % [
		summary.month_index, summary.status, summary.start_sim_tick, summary.end_sim_tick,
		summary.event_count, summary.error_count,
		"\n".join(phase_lines),
	]


func _on_map_cell_pressed(runtime_id: int) -> void:
	_selected_cell_runtime_id = runtime_id
	_selected_runtime_id = runtime_id
	_selection_kind = &"cell"
	_data_tabs.current_tab = 2
	_refresh_all()


func _on_character_selected(index: int) -> void:
	_select_character(int(_character_list.get_item_metadata(index)))


func _on_cell_character_selected(index: int) -> void:
	_select_character(int(_cell_character_list.get_item_metadata(index)))


func _select_character(runtime_id: int) -> void:
	_selected_runtime_id = runtime_id
	_selection_kind = &"character"
	_show_character_detail(runtime_id)
	_refresh_character_history()


func _on_organization_selected(index: int) -> void:
	_selected_runtime_id = int(_organization_list.get_item_metadata(index))
	_selection_kind = &"organization"
	_show_organization_detail(_selected_runtime_id)


func _on_location_selected(index: int) -> void:
	_selected_runtime_id = int(_location_list.get_item_metadata(index))
	_selection_kind = &"location"
	_show_location_detail(_selected_runtime_id)


func _on_initialize_pressed() -> void:
	var seed_text := _seed_input.text.strip_edges()
	if not seed_text.is_valid_int():
		_ui_message = "世界种子必须是int64整数。"
		_refresh_error_only()
		return
	_initialize_world(seed_text.to_int())


func _on_reset_pressed() -> void:
	var errors: Array[String] = _run_controller.reset_same_seed()
	_ui_message = "已用相同种子重置世界。" if errors.is_empty() else "重置失败：%s" % " | ".join(errors)
	_selected_cell_runtime_id = 0
	_selected_runtime_id = 0
	_selection_kind = &"cell"
	_refresh_all()


func _on_save_pressed() -> void:
	_run_controller.pause()
	var errors: Array[String] = _session.save_game(QUICK_SAVE_PATH)
	_ui_message = "快速存档完成：%s" % QUICK_SAVE_PATH if errors.is_empty() else "存档失败：%s" % " | ".join(errors)
	_refresh_all()


func _on_load_pressed() -> void:
	_run_controller.pause()
	var errors: Array[String] = _session.load_game(QUICK_SAVE_PATH)
	if not errors.is_empty():
		_ui_message = "读档失败：%s" % " | ".join(errors)
		_refresh_all()
		return
	_selected_cell_runtime_id = 0
	_selected_runtime_id = 0
	_selection_kind = &"cell"
	_ui_message = "已读取快速存档：%s" % QUICK_SAVE_PATH
	_refresh_all()


func _on_run_pressed() -> void:
	_ui_message = "已开始连续运行。" if _run_controller.run_continuously() else "无法开始连续运行。"
	_refresh_all()


func _on_pause_pressed() -> void:
	_run_controller.pause()
	_ui_message = "已人工暂停。"
	_refresh_all()


func _on_step_pressed() -> void:
	_ui_message = _format_results("单步阶段", _run_controller.step_one_phase())
	_refresh_all()


func _on_month_pressed() -> void:
	_ui_message = _format_results("运行一月", _run_controller.run_to_next_month_boundary())
	_refresh_all()


func _on_speed_selected(index: int) -> void:
	if index >= 0 and index < SPEED_LEVELS.size() and _run_controller != null:
		_run_controller.set_display_speed(SPEED_LEVELS[index])
	_refresh_all()


func _on_observation_tab_changed(_tab_index: int) -> void:
	_refresh_active_information_tab()


func _on_world_event_months_changed(_value: float) -> void:
	_refresh_world_event_feed()


func _on_character_history_months_changed(_value: float) -> void:
	_refresh_character_history()


func _on_world_event_meta_clicked(meta: Variant) -> void:
	var value := String(meta)
	if not value.begins_with("character:"):
		return
	var runtime_id_text := value.trim_prefix("character:")
	if not runtime_id_text.is_valid_int():
		return
	var runtime_id := runtime_id_text.to_int()
	_data_tabs.current_tab = 0
	_select_character(runtime_id)
	_select_item_by_metadata(_character_list, runtime_id)
	_observation_tabs.current_tab = 2


func _on_detail_meta_clicked(meta: Variant) -> void:
	var value := String(meta)
	if value.begins_with("character:"):
		var runtime_id_text := value.trim_prefix("character:")
		if not runtime_id_text.is_valid_int():
			return
		var runtime_id := runtime_id_text.to_int()
		_data_tabs.current_tab = 0
		_select_character(runtime_id)
		_select_item_by_metadata(_character_list, runtime_id)
		_observation_tabs.current_tab = 2
	elif value.begins_with("location:"):
		var runtime_id_text := value.trim_prefix("location:")
		if not runtime_id_text.is_valid_int():
			return
		_select_location(runtime_id_text.to_int())


func _select_location(runtime_id: int) -> void:
	var location: RefCounted = _session.get_location_detail(runtime_id)
	if location == null:
		return
	_selected_cell_runtime_id = location.cell_runtime_id
	_selected_runtime_id = runtime_id
	_selection_kind = &"location"
	_data_tabs.current_tab = 2
	_observation_tabs.current_tab = 0
	_refresh_all()
	_select_item_by_metadata(_location_list, runtime_id)


func _refresh_active_information_tab() -> void:
	if _session == null or not _session.is_initialized() or _observation_tabs == null:
		return
	match _observation_tabs.current_tab:
		1: _refresh_world_event_feed()
		2: _refresh_character_history()


func _refresh_world_event_feed() -> void:
	if _session == null or not _session.is_initialized():
		return
	var months := int(_world_event_months.value)
	var feed: RefCounted = _session.get_world_event_feed(months)
	var lines := PackedStringArray()
	lines.append("[font_size=16][b]世界要闻 · 过去%d个月[/b][/font_size]" % months)
	lines.append("[color=#ff7777]关键%d[/color] · [color=#e8c767]重要%d[/color] · [color=#9cc5ff]重点角色一般行为%d[/color]\n" % [feed.critical_count, feed.important_count, feed.focus_general_count])
	var last_date := ""
	for entry: Dictionary in feed.entries:
		var date := String(entry["calendar_display"])
		if date != last_date:
			lines.append("\n[color=#7f91a8]── %s ──[/color]" % date)
			last_date = date
		var importance := StringName(entry["importance"])
		var marker := "◆" if importance == &"critical" else ("●" if importance == &"important" else "·")
		var color := "#ff7777" if importance == &"critical" else ("#e8c767" if importance == &"important" else "#9cc5ff")
		var actor := String(entry["actor_display_name"])
		if int(entry["actor_runtime_id"]) > 0:
			actor = "[url=character:%d]%s%s[/url]" % [entry["actor_runtime_id"], actor, " ★" if bool(entry["is_focus_character"]) else ""]
		lines.append("[color=%s]%s[/color] [b]%s[/b] · %s" % [color, marker, actor, entry["title"]])
		lines.append("  %s" % entry["description"])
	if feed.entries.is_empty():
		lines.append("\n当前范围内没有符合默认口径的关键行为。")
	_world_event_view.text = "\n".join(lines)


func _refresh_character_history() -> void:
	if _session == null or not _session.is_initialized():
		return
	if _selection_kind != &"character" or _selected_runtime_id <= 0:
		_character_history_label.text = "请先从人物列表、地图或世界要闻选择人物"
		_character_history_view.text = "选择人物后，这里会显示其过去 N 个月的完整 Job 行动履历。"
		return
	var months := int(_character_history_months.value)
	var history: RefCounted = _session.get_character_activity_history(_selected_runtime_id, months)
	if history == null:
		_character_history_label.text = "人物不存在"
		_character_history_view.text = "无法读取人物履历。"
		return
	_character_history_label.text = "%s%s · 行动履历" % [history.character_display_name, " ★重点" if history.is_focus_character else ""]
	var lines := PackedStringArray()
	lines.append("[font_size=16][b]过去%d个月 · %d条行动记录[/b][/font_size]" % [months, history.entries.size()])
	var last_date := ""
	for entry: Dictionary in history.entries:
		var date := String(entry["calendar_display"])
		if date != last_date:
			lines.append("\n[color=#7f91a8]── %s ──[/color]" % date)
			last_date = date
		var importance := StringName(entry["importance"])
		var color := "#ff7777" if importance == &"critical" else ("#e8c767" if importance == &"important" else "#b8c7d9")
		lines.append("[color=%s]●[/color] [b]#%d %s[/b] [%s]" % [color, entry["job_runtime_id"], entry["title"], entry["status_display"]])
		lines.append("  %s" % entry["description"])
	if history.entries.is_empty():
		lines.append("\n该人物在当前时间范围内没有 Job 行动记录。")
	_character_history_view.text = "\n".join(lines)


func _format_results(action: String, results: Array[CommandExecutionResult]) -> String:
	if results.is_empty():
		return "%s未执行。" % action
	for result: CommandExecutionResult in results:
		if not result.is_accepted():
			return "%s被拒绝：%s。" % [action, result.validation.result_code]
	var flow: RefCounted = _run_controller.get_flow_snapshot()
	return "%s发生错误：%s。" % [action, flow.last_error_code] if flow.status == &"error_paused" else "%s完成。" % action


func _format_next_moment(moment: Dictionary) -> String:
	match moment.get("kind"):
		&"phase":
			return "月%d / 阶段%d %s" % [moment.get("month_index", 0), moment.get("phase_index", 0), moment.get("phase_id", "-")]
		&"month_start":
			return "开始月份#%d" % moment.get("month_index", 0)
		&"error":
			return "错误：%s" % moment.get("error_code", "unknown")
	return "-"


func _select_item_by_metadata(list: ItemList, runtime_id: int) -> void:
	for index: int in range(list.item_count):
		if int(list.get_item_metadata(index)) == runtime_id:
			list.select(index)
			return


func _refresh_error_only() -> void:
	_error_message.text = _ui_message


func _abundance_short(abundance: StringName) -> String:
	match abundance:
		&"poor": return "贫"
		&"rich": return "富"
	return "常"


func _owner_short(owner_name: String) -> String:
	if owner_name.is_empty():
		return "无主"
	return owner_name.trim_suffix("宗").trim_suffix("谷").trim_suffix("门").trim_suffix("观")


func _cell_color(abundance: StringName, is_owned: bool) -> Color:
	var color := Color(0.48, 0.52, 0.58, 1.0)
	match abundance:
		&"poor": color = Color(0.62, 0.48, 0.34, 1.0)
		&"rich": color = Color(0.36, 0.68, 0.47, 1.0)
	if is_owned:
		color = color.lightened(0.12)
	return color


# ─────────────────────────────────────────────────────────────
# M6 玩家循环：神灵安排窗口（动态构建，挂载于 Page 底部）
# ─────────────────────────────────────────────────────────────

## 动态创建神灵窗口控件并挂到 Page（VBox）底部；默认隐藏，月末暂停时由 _refresh_divine_window 显示。
func _build_divine_window() -> void:
	_divine_window = PanelContainer.new()
	_divine_window.visible = false
	_divine_window.add_theme_constant_override("margin_left", 0)
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.10, 0.07, 0.16, 1.0)
	panel_style.border_color = Color(0.55, 0.4, 0.75, 1.0)
	panel_style.set_border_width_all(1)
	_divine_window.add_theme_stylebox_override("panel", panel_style)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_top", 9)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_bottom", 9)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)

	var title := Label.new()
	title.text = "⚡ 神灵安排窗口 · 针对下月的神谕（仅改变前提，不保证意图实现）"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(0.86, 0.74, 0.96, 1.0))

	_divine_mode = OptionButton.new()
	_divine_mode.add_item("位置投物（降下仙物）")
	_divine_mode.add_item("定向重伤（伤其命脉）")
	_divine_mode.item_selected.connect(_on_divine_mode_selected)

	_drop_section = VBoxContainer.new()
	_drop_section.add_theme_constant_override("separation", 3)
	var item_label := Label.new(); item_label.text = "投放物品"
	_divine_item = OptionButton.new(); _divine_item.custom_minimum_size = Vector2(300, 0)
	var cell_label := Label.new(); cell_label.text = "目标地图格"
	_divine_cell = OptionButton.new(); _divine_cell.custom_minimum_size = Vector2(300, 0)
	_drop_section.add_child(item_label)
	_drop_section.add_child(_divine_item)
	_drop_section.add_child(cell_label)
	_drop_section.add_child(_divine_cell)

	_wound_section = VBoxContainer.new()
	_wound_section.visible = false
	_wound_section.add_theme_constant_override("separation", 3)
	var char_label := Label.new(); char_label.text = "目标人物（存活）"
	_divine_character = OptionButton.new(); _divine_character.custom_minimum_size = Vector2(300, 0)
	_wound_section.add_child(char_label)
	_wound_section.add_child(_divine_character)

	_divine_submit = Button.new()
	_divine_submit.text = "下达神谕"
	_divine_submit.pressed.connect(_on_divine_submit_pressed)

	var pending_label := Label.new(); pending_label.text = "待生效神谕（下月 start_month 时应用）"
	_divine_pending = ItemList.new()
	_divine_pending.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_divine_pending.custom_minimum_size = Vector2(0, 64)

	vbox.add_child(title)
	vbox.add_child(_divine_mode)
	vbox.add_child(_drop_section)
	vbox.add_child(_wound_section)
	vbox.add_child(_divine_submit)
	vbox.add_child(pending_label)
	vbox.add_child(_divine_pending)
	margin.add_child(vbox)
	_divine_window.add_child(margin)
	var page: Node = _workbench_margin.get_node_or_null("Page")
	if page != null:
		page.add_child(_divine_window)


func _refresh_divine_window() -> void:
	if _session == null or not _session.is_initialized() or _divine_window == null:
		return
	var open: bool = _session.is_divine_window_open()
	if not open:
		_divine_window.visible = false
		_divine_window_populated = false
		return
	_divine_window.visible = true
	if not _divine_window_populated:
		_populate_divine_window()
		_divine_window_populated = true
	_refresh_divine_pending()


func _populate_divine_window() -> void:
	_divine_item.clear()
	for entry: Dictionary in _session.get_droppable_item_library():
		var idx: int = _divine_item.item_count
		_divine_item.add_item(String(entry["display_name"]))
		_divine_item.set_item_metadata(idx, String(entry["item_definition_id"]))
	if _divine_item.item_count > 0:
		_divine_item.select(0)

	_divine_cell.clear()
	var map: RefCounted = _session.get_map_overview()
	for cell: RefCounted in map.cells:
		var idx: int = _divine_cell.item_count
		_divine_cell.add_item("%s（%d,%d）" % [cell.display_name, cell.x, cell.y])
		_divine_cell.set_item_metadata(idx, cell.runtime_id)
	if _divine_cell.item_count > 0:
		_divine_cell.select(0)

	_divine_character.clear()
	for character: RefCounted in _session.get_character_summaries():
		if character.life_state == &"dead":
			continue
		var idx: int = _divine_character.item_count
		_divine_character.add_item("%s · %s" % [character.display_name, character.realm_display_name])
		_divine_character.set_item_metadata(idx, character.runtime_id)
	if _divine_character.item_count > 0:
		_divine_character.select(0)


func _refresh_divine_pending() -> void:
	_divine_pending.clear()
	var cmds: Array[Dictionary] = _session.get_pending_divine_commands()
	if cmds.is_empty():
		_divine_pending.add_item("（暂无待生效神谕）")
		return
	for cmd: Dictionary in cmds:
		var text: String
		if String(cmd["intervention_type"]) == "drop_item":
			text = "投物：%s → 格#%d" % [cmd["item_definition_id"], int(cmd["target_cell_runtime_id"])]
		else:
			text = "重伤：人物#%d" % int(cmd["target_character_runtime_id"])
		_divine_pending.add_item(text)


func _on_divine_mode_selected(_index: int) -> void:
	var is_drop: bool = _divine_mode.selected == 0
	_drop_section.visible = is_drop
	_wound_section.visible = not is_drop


func _on_divine_submit_pressed() -> void:
	if _session == null or not _session.is_initialized():
		return
	var result: CommandExecutionResult
	if _divine_mode.selected == 0:
		if _divine_item.item_count == 0 or _divine_cell.item_count == 0 or _divine_item.selected < 0 or _divine_cell.selected < 0:
			_ui_message = "神灵窗口：请先选择投放物品与目标地图格。"
			_refresh_all()
			return
		var item_id: String = String(_divine_item.get_selected_metadata())
		var cell_id: int = int(_divine_cell.get_selected_metadata())
		result = _session.submit_divine_intervention(&"drop_item", {
			"item_definition_id": item_id, "target_cell_runtime_id": cell_id,
		})
		_ui_message = "神灵投物已下达，将于下月生效。" if result.is_accepted() else "神灵投物被拒绝：%s" % result.validation.result_code
	else:
		if _divine_character.item_count == 0 or _divine_character.selected < 0:
			_ui_message = "神灵窗口：请先选择目标人物。"
			_refresh_all()
			return
		var char_id: int = int(_divine_character.get_selected_metadata())
		result = _session.submit_divine_intervention(&"wound", {
			"target_character_runtime_id": char_id,
		})
		_ui_message = "神灵重伤已下达，将于下月生效。" if result.is_accepted() else "神灵重伤被拒绝：%s" % result.validation.result_code
	_refresh_all()
