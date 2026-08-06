extends SceneTree

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const REGRESSION_SEED: int = 271828
const TARGET_YEAR_COUNT: int = 10
const PHASES_PER_MONTH: int = 6
const SAVE_PATH: String = "user://gate1_performance_baseline.gwsave"

var _session: SimulationSession
var _controller: RefCounted
var _baseline_object_count: int = 0
var _baseline_resource_count: int = 0
var _session_weak: WeakRef
var _world_weak: WeakRef
var _character_weak: WeakRef
var _event_weak: WeakRef


func _init() -> void:
	call_deferred("_run_baseline")


func _run_baseline() -> void:
	_baseline_object_count = int(Performance.get_monitor(Performance.OBJECT_COUNT))
	_baseline_resource_count = int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	var peak_object_count := _baseline_object_count
	var peak_resource_count := _baseline_resource_count
	var peak_static_memory_bytes := int(Performance.get_monitor(Performance.MEMORY_STATIC))

	var calendar := CalendarService.new()
	var calendar_errors := calendar.load_default_tables()
	if not calendar_errors.is_empty():
		_fail("历法加载失败：%s" % " | ".join(calendar_errors))
		return
	var target_month_count := calendar.get_month_count_before_year(TARGET_YEAR_COUNT)

	var initialize_started_usec := Time.get_ticks_usec()
	_session = SimulationSession.new()
	var errors := _session.initialize(REGRESSION_SEED)
	var initialize_elapsed_usec := Time.get_ticks_usec() - initialize_started_usec
	if not errors.is_empty():
		_fail("会话初始化失败：%s" % " | ".join(errors))
		return

	_controller = RUN_CONTROLLER_SCRIPT.new(_session)
	_controller.set_display_speed(&"instant")
	_controller.run_continuously()
	var simulation_started_usec := Time.get_ticks_usec()
	for _phase_index: int in range(target_month_count * PHASES_PER_MONTH):
		if not _controller.update(0.0):
			_fail("10 年模拟提前停止。")
			return
		peak_object_count = maxi(peak_object_count, int(Performance.get_monitor(Performance.OBJECT_COUNT)))
		peak_resource_count = maxi(peak_resource_count, int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)))
		peak_static_memory_bytes = maxi(peak_static_memory_bytes, int(Performance.get_monitor(Performance.MEMORY_STATIC)))
	_controller.pause()
	var simulation_elapsed_usec := Time.get_ticks_usec() - simulation_started_usec

	var hash_started_usec := Time.get_ticks_usec()
	var state_hash := _session.calculate_state_hash()
	var hash_elapsed_usec := Time.get_ticks_usec() - hash_started_usec
	var save_started_usec := Time.get_ticks_usec()
	errors = _session.save_game(SAVE_PATH)
	var save_elapsed_usec := Time.get_ticks_usec() - save_started_usec
	if not errors.is_empty():
		_fail("10 年存档失败：%s" % " | ".join(errors))
		return
	var absolute_save_path := ProjectSettings.globalize_path(SAVE_PATH)
	var save_size_bytes := FileAccess.get_file_as_bytes(SAVE_PATH).size()
	var overview := _session.get_world_overview()
	var world: WorldState = _session.get_world_state_reference()
	_session_weak = weakref(_session)
	_world_weak = weakref(world)
	_character_weak = weakref(world.characters.get_character(world.characters.get_runtime_ids()[0]))
	_event_weak = weakref(world.event_store.get_recent_events(1)[0])

	print("GATE1_PERFORMANCE seed=%d years=%d months=%d phases=%d events=%d final_tick=%d next_runtime_id=%d hash=%s init_ms=%.3f simulation_ms=%.3f hash_ms=%.3f save_ms=%.3f save_bytes=%d baseline_objects=%d peak_objects=%d baseline_resources=%d peak_resources=%d peak_static_memory_bytes=%d" % [
		REGRESSION_SEED,
		TARGET_YEAR_COUNT,
		target_month_count,
		target_month_count * PHASES_PER_MONTH,
		overview.event_count,
		overview.absolute_sim_tick,
		overview.next_runtime_id,
		state_hash,
		float(initialize_elapsed_usec) / 1000.0,
		float(simulation_elapsed_usec) / 1000.0,
		float(hash_elapsed_usec) / 1000.0,
		float(save_elapsed_usec) / 1000.0,
		save_size_bytes,
		_baseline_object_count,
		peak_object_count,
		_baseline_resource_count,
		peak_resource_count,
		peak_static_memory_bytes,
	])

	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(absolute_save_path)
	overview = null
	world = null
	calendar = null
	_controller = null
	_session = null
	call_deferred("_report_release_and_quit")


func _report_release_and_quit() -> void:
	for frame_index: int in range(3):
		await process_frame
		print("GATE1_RELEASE frame=%d baseline_objects=%d released_objects=%d baseline_resources=%d released_resources=%d session_alive=%s world_alive=%s character_alive=%s event_alive=%s" % [
			frame_index + 1,
			_baseline_object_count,
			int(Performance.get_monitor(Performance.OBJECT_COUNT)),
			_baseline_resource_count,
			int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)),
			str(_session_weak.get_ref() != null),
			str(_world_weak.get_ref() != null),
			str(_character_weak.get_ref() != null),
			str(_event_weak.get_ref() != null),
		])
	quit(0)


func _fail(message: String) -> void:
	push_error(message)
	_controller = null
	_session = null
	quit(1)
