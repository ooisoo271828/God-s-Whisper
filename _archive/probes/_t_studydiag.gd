extends SceneTree

## 研习死锁定位：60 月逐人统计「当前阶段可达缺书」数 + study_technique 任务状态分布。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")
const CONFIG_SERVICE_SCRIPT := preload("res://src/sim/config/config_service.gd")
const PHASES_PER_MONTH: int = 6

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var seed: int = 271828
	var months: int = 60
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			seed = int(arg.get_slice("=", 1))
		elif arg.begins_with("--months="):
			months = int(arg.get_slice("=", 1))
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(seed)
	if not errors.is_empty():
		print("PROBE_ERR ", " | ".join(errors))
		quit(1)
		return
	var controller: RefCounted = RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(&"instant") or not controller.run_continuously():
		print("PROBE_ERR controller_start_failed")
		quit(1)
		return
	for month: int in range(months):
		for phase: int in range(PHASES_PER_MONTH):
			if not controller.update(0.0):
				print("PROBE_ERR update_failed")
				quit(1)
				return
	controller.pause()
	var ws: Variant = session.get_world_state_reference()
	var catalog: ConfigCatalog = null
	var csres := CONFIG_SERVICE_SCRIPT.new().load_default_manifest()
	if csres.is_success():
		catalog = csres.catalog
	var stage_books: RefCounted = STAGE_BOOK_SCRIPT.new(catalog)

	# 逐人：当前阶段可达缺书数 + study/writ e任务状态
	var study_by_status: Dictionary = {}
	var write_by_status: Dictionary = {}
	var zero_book_chars: int = 0
	var ge1_book_chars: int = 0
	var chars_with_study_job_ever: int = 0
	var total_alive: int = 0
	var book_count_hist: Dictionary = {}  # 当前阶段可达缺书数 -> 人数
	for chd in ws.characters.to_canonical_array():
		var c: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c == null or c.life_state != &"alive":
			continue
		total_alive += 1
		var avail: Dictionary = stage_books.select_accessible_missing_current_stage_book(ws, c)
		var nb: int = 0 if avail.is_empty() else 1
		book_count_hist[nb] = int(book_count_hist.get(nb, 0)) + 1
		if nb == 0:
			zero_book_chars += 1
		else:
			ge1_book_chars += 1
		for job in c.decision_state.jobs:
			var jt: StringName = job.job_type
			var stt: StringName = job.status
			if jt == &"study_technique":
				study_by_status[String(stt)] = int(study_by_status.get(String(stt), 0)) + 1
			elif jt == &"write_technique":
				write_by_status[String(stt)] = int(write_by_status.get(String(stt), 0)) + 1

	print("STUDY_DIAG " + JSON.stringify({
		"seed": seed, "months": months, "total_alive": total_alive,
		"zero_current_stage_book_chars": zero_book_chars,
		"ge1_current_stage_book_chars": ge1_book_chars,
		"book_count_hist": book_count_hist,
		"study_technique_by_status": study_by_status,
		"write_technique_by_status": write_by_status,
	}))
	quit(0)
