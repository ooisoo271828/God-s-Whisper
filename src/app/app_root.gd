extends Control

const BOOTSTRAP_SEED: int = 271828
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const SPEED_LEVELS: Array[StringName] = [&"slow", &"normal", &"fast", &"instant"]

@onready var _engine_value: Label = %EngineValue
@onready var _project_version_value: Label = %ProjectVersionValue
@onready var _rules_version_value: Label = %RulesVersionValue
@onready var _status_value: Label = %StatusValue
@onready var _seed_value: Label = %SeedValue
@onready var _tick_value: Label = %TickValue
@onready var _calendar_value: Label = %CalendarValue
@onready var _data_version_value: Label = %DataVersionValue
@onready var _manifest_hash_value: Label = %ManifestHashValue
@onready var _next_id_value: Label = %NextIdValue
@onready var _random_value: Label = %RandomValue
@onready var _event_count_value: Label = %EventCountValue
@onready var _state_hash_value: Label = %StateHashValue
@onready var _flow_value: Label = %FlowValue
@onready var _control_value: Label = %ControlValue
@onready var _next_moment_value: Label = %NextMomentValue
@onready var _seed_input: LineEdit = %SeedInput
@onready var _speed_select: OptionButton = %SpeedSelect
@onready var _log_view: RichTextLabel = %LogView

var _session: SimulationSession
var _run_controller: RefCounted
var _ui_message: String = ""


func _ready() -> void:
	for speed_level: StringName in SPEED_LEVELS:
		_speed_select.add_item(String(speed_level))
	_speed_select.select(1)
	_seed_input.text = str(BOOTSTRAP_SEED)
	_initialize_world(BOOTSTRAP_SEED)


func _process(delta: float) -> void:
	if _run_controller != null and _run_controller.update(delta):
		_refresh_view()


func _refresh_view() -> void:
	var snapshot := _session.get_world_overview()
	var engine_version: Dictionary = Engine.get_version_info()
	_engine_value.text = str(engine_version.get("string", "unknown"))
	_project_version_value.text = snapshot.project_version
	_rules_version_value.text = snapshot.rules_version
	_status_value.text = str(snapshot.status)
	_seed_value.text = str(snapshot.world_seed)
	_tick_value.text = str(snapshot.absolute_sim_tick)
	_calendar_value.text = snapshot.calendar_display
	_data_version_value.text = snapshot.data_version
	_manifest_hash_value.text = snapshot.data_manifest_hash.left(16) + "…" if not snapshot.data_manifest_hash.is_empty() else "-"
	_next_id_value.text = str(snapshot.next_runtime_id)
	_random_value.text = "%s / %d流" % [snapshot.random_algorithm_version, snapshot.random_stream_count]
	_event_count_value.text = str(snapshot.event_count)
	_state_hash_value.text = snapshot.state_hash.left(16) + "…" if not snapshot.state_hash.is_empty() else "-"
	var flow: RefCounted = _run_controller.get_flow_snapshot()
	_flow_value.text = "月%d / 阶段%d %s / %s" % [
		flow.month_index, flow.phase_index, flow.phase_id, flow.status,
	]
	_control_value.text = "连续运行 / %s" % _run_controller.get_display_speed() if _run_controller != null and _run_controller.is_running_continuously() else "人工暂停"
	_next_moment_value.text = _format_next_moment()
	var visible_logs := snapshot.log_lines
	if not _ui_message.is_empty():
		visible_logs.append(_ui_message)
	_log_view.text = "\n".join(visible_logs)


func _on_initialize_pressed() -> void:
	var seed_text := _seed_input.text.strip_edges()
	if not seed_text.is_valid_int():
		_ui_message = "[调试窗口] 世界种子必须是int64整数。"
		_refresh_view()
		return
	_initialize_world(seed_text.to_int())


func _on_reset_pressed() -> void:
	if _session == null or not _session.is_initialized():
		_on_initialize_pressed()
		return
	_ui_message = ""
	var errors: Array[String] = _run_controller.reset_same_seed()
	if not errors.is_empty():
		_ui_message = "[调试窗口] 重置失败：%s" % " | ".join(errors)
	else:
		_ui_message = "[调试窗口] 已用相同种子重置世界。"
	_refresh_view()


func _on_test_advance_pressed() -> void:
	if _session == null or not _session.is_initialized():
		_ui_message = "[调试窗口] 请先初始化世界。"
		_refresh_view()
		return
	var result := _session.submit_advance_time(1440)
	_ui_message = "[调试窗口] 已提交推进一农历日的测试命令。" if result.is_accepted() else "[调试窗口] 测试推进被拒绝：%s" % result.validation.result_code
	_refresh_view()


func _on_run_pressed() -> void:
	if _run_controller != null and _run_controller.run_continuously():
		_ui_message = "[运行控制] 已开始连续运行。"
	else:
		_ui_message = "[运行控制] 无法开始连续运行。"
	_refresh_view()


func _on_pause_pressed() -> void:
	if _run_controller != null:
		_run_controller.pause()
	_ui_message = "[运行控制] 已人工暂停。"
	_refresh_view()


func _on_step_phase_pressed() -> void:
	var results: Array[CommandExecutionResult] = _run_controller.step_one_phase()
	_ui_message = _format_control_results("单步阶段", results)
	_refresh_view()


func _on_run_month_pressed() -> void:
	var results: Array[CommandExecutionResult] = _run_controller.run_to_next_month_boundary()
	_ui_message = _format_control_results("运行至下一月界", results)
	_refresh_view()


func _on_speed_selected(index: int) -> void:
	if index >= 0 and index < SPEED_LEVELS.size() and _run_controller != null:
		_run_controller.set_display_speed(SPEED_LEVELS[index])
	_refresh_view()


func _initialize_world(seed: int) -> void:
	_session = SimulationSession.new()
	var errors := _session.initialize(seed)
	_ui_message = ""
	if not errors.is_empty():
		_ui_message = "[调试窗口] 初始化失败：%s" % " | ".join(errors)
		push_error(_ui_message)
	else:
		_seed_input.text = str(seed)
		_run_controller = RUN_CONTROLLER_SCRIPT.new(_session)
		_run_controller.set_display_speed(SPEED_LEVELS[_speed_select.selected])
	_refresh_view()


func _format_next_moment() -> String:
	if _run_controller == null:
		return "-"
	var moment: Dictionary = _run_controller.get_next_key_moment()
	match moment.get("kind"):
		&"phase":
			return "月%d 阶段%d：%s" % [moment.get("month_index", 0), moment.get("phase_index", 0), moment.get("phase_id", "-")]
		&"month_start":
			return "显式开始月份#%d" % moment.get("month_index", 0)
		&"error":
			return "错误暂停：%s" % moment.get("error_code", "unknown")
	return "-"


func _format_control_results(action: String, results: Array[CommandExecutionResult]) -> String:
	if results.is_empty():
		return "[运行控制] %s未执行。" % action
	for result: CommandExecutionResult in results:
		if not result.is_accepted():
			return "[运行控制] %s被拒绝：%s。" % [action, result.validation.result_code]
	var flow: RefCounted = _run_controller.get_flow_snapshot()
	if flow.status == &"error_paused":
		return "[运行控制] %s发生阶段错误：%s。" % [action, flow.last_error_code]
	return "[运行控制] %s完成。" % action
