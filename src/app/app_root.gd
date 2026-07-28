extends Control

const BOOTSTRAP_SEED: int = 271828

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
@onready var _seed_input: LineEdit = %SeedInput
@onready var _log_view: RichTextLabel = %LogView

var _session: SimulationSession
var _ui_message: String = ""


func _ready() -> void:
	_seed_input.text = str(BOOTSTRAP_SEED)
	_initialize_world(BOOTSTRAP_SEED)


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
	var errors := _session.reset(_session.get_world_overview().world_seed)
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


func _initialize_world(seed: int) -> void:
	_session = SimulationSession.new()
	var errors := _session.initialize(seed)
	_ui_message = ""
	if not errors.is_empty():
		_ui_message = "[调试窗口] 初始化失败：%s" % " | ".join(errors)
		push_error(_ui_message)
	else:
		_seed_input.text = str(seed)
	_refresh_view()
