extends SceneTree

## 研习断链诊断（60 月）：区分三种断链形态——
## A 包里有当前阶段书（→ 问题在排产/评分）
## B 包里只有非当前阶段书（→ 掉落境界错位）
## C 包里没书（→ 获取链断）
## 另统计 start_study 拒绝原因分布（直接调服务端 API 试研习）。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")
const CONFIG_SERVICE_SCRIPT := preload("res://src/sim/config/config_service.gd")
const PROGRESSION_SCRIPT := preload("res://src/sim/characters/cultivation_progression_service.gd")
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
	var progression: RefCounted = PROGRESSION_SCRIPT.new(catalog)

	var alive: int = 0
	var type_a: int = 0   # 包里有当前阶段书
	var type_b: int = 0   # 包里只有非当前阶段书
	var type_c: int = 0   # 包里没书
	var book_owned_total: int = 0
	var current_stage_books_in_bag: int = 0
	var all_book_items: int = 0
	var unowned_ground_books: int = 0
	var detail: Array = []
	# start_study 服务端直测：挑"包里有当前阶段书"的角色试研习，统计拒绝原因
	var study_reject_reasons: Dictionary = {}
	var study_tested: int = 0

	for chd in ws.characters.to_canonical_array():
		var c: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c == null or c.life_state != &"alive":
			continue
		alive += 1
		# 当前阶段池的章节集合
		var current_chapters: Dictionary = {}
		for entry: Dictionary in stage_books.current_stage_entries(c):
			current_chapters[StringName(entry["chapter_id"])] = true
		var owned_books: Array = []   # 包里的功法书
		var owned_current_stage: Array = []  # 包里属于当前阶段池的书
		for item in ws.items.get_items_owned_by(c.runtime_id):
			if item.content_chapter_ids.is_empty():
				continue
			book_owned_total += 1
			owned_books.append(item)
			for ch: StringName in item.content_chapter_ids:
				if current_chapters.has(ch):
					owned_current_stage.append(item)
					break
		if not owned_current_stage.is_empty():
			type_a += 1
			current_stage_books_in_bag += owned_current_stage.size()
		elif not owned_books.is_empty():
			type_b += 1
		else:
			type_c += 1
		# 服务端直测：用包里的当前阶段书试 start_study
		if not owned_current_stage.is_empty() and study_tested < 12:
			var item: Variant = owned_current_stage[0]
			var target_chapter: StringName = &""
			for ch: StringName in item.content_chapter_ids:
				if current_chapters.has(ch):
					target_chapter = ch
					break
			var res: Dictionary = progression.start_study(ws, c.runtime_id, item.runtime_id, target_chapter)
			study_tested += 1
			var code: String = String(res.get("error_code", "accepted"))
			study_reject_reasons[code] = int(study_reject_reasons.get(code, 0)) + 1
		detail.append({
			"id": String(c.definition_id), "realm": String(c.realm_definition_id),
			"path": String(c.path_definition_id),
			"books_owned": owned_books.size(), "current_stage_in_bag": owned_current_stage.size(),
			"mastered": int(stage_books.progress(c)["mastered_count"]),
		})

	# 全世界的功法书分布
	for raw_item: Dictionary in ws.items.to_canonical_array():
		var item: Variant = ws.items.get_item(int(raw_item["runtime_id"]))
		if item.content_chapter_ids.is_empty():
			continue
		all_book_items += 1
		if item.owner_character_runtime_id <= 0 and item.container_item_runtime_id <= 0:
			unowned_ground_books += 1

	detail.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["current_stage_in_bag"]) > int(b["current_stage_in_bag"])
	)
	print("STUDY_DIAG " + JSON.stringify({
		"alive": alive, "type_a_has_current_stage_book": type_a,
		"type_b_only_other_stage": type_b, "type_c_no_book": type_c,
		"book_owned_total": book_owned_total,
		"current_stage_books_in_bag": current_stage_books_in_bag,
		"all_book_items": all_book_items, "unowned_ground_books": unowned_ground_books,
		"study_direct_test": {"tested": study_tested, "reject_reasons": study_reject_reasons},
		"detail_top": detail.slice(0, 12),
	}))
	quit(0)
