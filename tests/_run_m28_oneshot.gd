extends SceneTree

## m28 存读档等价性（5+5=10）的跨进程单进程包装（2026-08-11 正法化）。
## 背景：原 test_m28_save_load 在同进程内开 3 个会话（连续10年/前5年/读档后5年），
## 踩 Godot StringName 全局表 + 静态状态跨会话污染 → 5+5 恒 ≠ 10（ID 差 2 等），
## 每次全量 T2 白跑 8 分钟还报假失败（full_regression.log 既存）。
## 正法（与 run_m1_determinism 同哲学）：每段模拟独立进程，各拥干净全局态。
##   进程 A:  --mode=continuous  连续跑 10 年 → 输出 10 年终点快照
##   进程 B1: --mode=save       跑 5 年 → 存档落盘 → 退出
##   进程 B2: --mode=resume     读 B1 档 → 再跑 5 年 → 输出 10 年终点快照
## 由 tools/run_m28_determinism.py 编排三进程，比对 A 与 B2 的四元组快照。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const REGRESSION_SEED: int = 271828
const PHASES_PER_MONTH: int = 6
const SAVE_PATH: String = "user://m28_cross_proc.gwsave"

var DUMP_ISSUES := false
var DUMP_CANONICAL := false
var TRACE_CHAR := -1
var TRACE_FIELD := false
const CANONICAL_DUMP_DIR := "E:/VibeCoding/God's Whisper"


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var mode: String = "continuous"
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--mode="):
			mode = arg.get_slice("=", 1)
		elif arg == "--dump-issues":
			DUMP_ISSUES = true
		elif arg == "--dump-canonical":
			DUMP_CANONICAL = true
		elif arg.begins_with("--trace-char="):
			TRACE_CHAR = int(arg.get_slice("=", 1))
		elif arg == "--trace-field":
			TRACE_FIELD = true
	var calendar := CalendarService.new()
	var calendar_errors: Array[String] = calendar.load_default_tables()
	if not calendar_errors.is_empty():
		printerr("M28_ONESHOOT error=calendar %s" % " | ".join(calendar_errors))
		quit(1)
		return
	var five_year_months: int = calendar.get_month_count_before_year(5)
	var ten_year_months: int = calendar.get_month_count_before_year(10)
	match mode:
		"continuous":
			var session := SimulationSession.new()
			var errors: Array[String] = session.initialize(REGRESSION_SEED)
			if not errors.is_empty():
				printerr("M28_ONESHOOT error=init %s" % " | ".join(errors))
				quit(1)
				return
			if not _run_months(session, five_year_months, "continuous"):
				quit(1)
				return
			var world_mid: WorldState = session.get_world_state_reference()
			printerr("M28_DEBUG continuous_5y_next_id=%d" % world_mid.runtime_id_allocator.next_runtime_id)
			_dump_counts("continuous@60", world_mid)
			if not _run_months(session, ten_year_months - five_year_months, "continuous"):
				quit(1)
				return
			_print_snapshot("continuous", session)
		"save":
			var session := SimulationSession.new()
			var errors: Array[String] = session.initialize(REGRESSION_SEED)
			if not errors.is_empty():
				printerr("M28_ONESHOOT error=init %s" % " | ".join(errors))
				quit(1)
				return
			if not _run_months(session, five_year_months, "save"):
				quit(1)
				return
			var world_before: WorldState = session.get_world_state_reference()
			printerr("M28_DEBUG save_before_next_id=%d" % world_before.runtime_id_allocator.next_runtime_id)
			_dump_counts("save@60", world_before)
			var save_errors: Array[String] = session.save_game(SAVE_PATH)
			if not save_errors.is_empty():
				printerr("M28_ONESHOOT error=save %s" % " | ".join(save_errors))
				quit(1)
				return
			printerr("M28_DEBUG save_after_next_id=%d" % world_before.runtime_id_allocator.next_runtime_id)
			print("M28_ONESHOOT mode=save months=%d saved=1" % five_year_months)
		"resume":
			var session := SimulationSession.new()
			var errors: Array[String] = session.load_game(SAVE_PATH)
			if not errors.is_empty():
				printerr("M28_ONESHOOT error=load %s" % " | ".join(errors))
				quit(1)
				return
			var world_loaded: WorldState = session.get_world_state_reference()
			printerr("M28_DEBUG resume_loaded_next_id=%d" % world_loaded.runtime_id_allocator.next_runtime_id)
			_dump_counts("resume_loaded@60", world_loaded)
			if not _run_months(session, ten_year_months - five_year_months, "resume"):
				quit(1)
				return
			_print_snapshot("resume", session)
		_:
			printerr("M28_ONESHOOT error=unknown_mode %s" % mode)
			quit(1)
			return
	quit(0)


func _run_months(session: SimulationSession, month_count: int, mode_label: String = "?") -> bool:
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(&"instant") or not controller.run_continuously():
		printerr("M28_ONESHOOT error=controller_start")
		return false
	var last_month_index: int = session.get_flow_control_state().get("month_index", 0)
	for phase_index: int in range(month_count * PHASES_PER_MONTH):
		if not controller.update(0.0):
			printerr("M28_ONESHOOT error=phase_%d" % phase_index)
			return false
		var cur_month: int = session.get_flow_control_state().get("month_index", 0)
		if cur_month != last_month_index:
			last_month_index = cur_month
			var w: WorldState = session.get_world_state_reference() as WorldState
			printerr("M28_MONTH mode=%s month=%d next_id=%d events=%d" % [mode_label, cur_month, w.runtime_id_allocator.next_runtime_id, w.event_store.to_canonical_array().size()])
			if TRACE_CHAR > 0:
				_trace_char(mode_label, cur_month, w)
			if TRACE_FIELD:
				_trace_field(mode_label, cur_month, w)
			if DUMP_ISSUES and cur_month == 74:
				_dump_issues(mode_label, 74, w)
			if DUMP_ISSUES and cur_month == 73:
				_dump_plunder_inputs(mode_label, 73, w, 501)
	controller.pause()
	return true


func _print_snapshot(mode: String, session: SimulationSession) -> void:
	var overview: WorldOverviewSnapshot = session.get_world_overview()
	var hash_value: String = session.calculate_state_hash()
	var w: WorldState = session.get_world_state_reference() as WorldState
	# 键名须与 tools/run_m28_determinism.py 的 COMPARE_KEYS 对齐（state_hash / event_count），
	# 否则编排器两侧都取到 None 会误判 PASS。
	print("M28_SNAPSHOT mode=%s state_hash=%s final_tick=%d event_count=%d next_runtime_id=%d" % [
		mode, hash_value, overview.absolute_sim_tick, overview.event_count, overview.next_runtime_id,
	])
	if DUMP_ISSUES:
		_dump_issues(mode, 120, w)
	_dump_counts(mode, w)
	if DUMP_CANONICAL:
		_dump_canonical_json(mode, w)


func _dump_counts(label: String, w: WorldState) -> void:
	var char_c: int = int(w.characters.get_count())
	var org_c: int = int(w.organizations.get_count())
	var item_arr: Array = Array(w.items.to_canonical_array())
	var trace_arr: Array = Array(w.traces.to_canonical_array())
	var rumor_arr: Array = Array(w.rumor_fields.to_canonical_array())
	var combat_arr: Array = Array(w.combat_service.to_canonical_array()) if w.combat_service != null else []
	var evt_arr: Array = Array(w.event_store.to_canonical_array())
	var pend_arr: Array = Array(w.event_queue.to_canonical_array())
	printerr("M28_COUNTS label=%s characters=%d organizations=%d items=%d traces=%d rumors=%d combat=%d events=%d pending_events=%d trade_offers=%d hatred=%d pending_divine=%d" % [
		label, char_c, org_c, item_arr.size(), trace_arr.size(), rumor_arr.size(), combat_arr.size(), evt_arr.size(), pend_arr.size(), w.trade_offers.size(), w.hatred_entries.size(), w.pending_divine_commands.size(),
	])
	printerr("M28_ORGSUB label=%s appointments=%d reports=%d issues=%d decisions=%d reservations=%d tasks=%d task_slots=%d shop_listings=%d" % [
		label, int(w.organizations.get_appointment_count()), int(w.organizations.get_report_count()), int(w.organizations.get_issue_count()), int(w.organizations.get_decision_count()), int(w.organizations.get_reservation_count()), int(w.organizations.get_task_count()), int(w.organizations.get_task_slot_count()), _sum_org_shop(w),
	])
	var subs: Dictionary = _sum_character_subs(w)
	printerr("M28_CHARSUB label=%s relationships=%d jobs=%d goals=%d info_items=%d commitments=%d issues=%d otc=%d strategies=%d bottlenecks=%d steps=%d" % [
		label, int(subs["relationships"]), int(subs["jobs"]), int(subs["goals"]), int(subs["info_items"]), int(subs["commitments"]), int(subs["issues"]), int(subs["otc"]), int(subs["strategies"]), int(subs["bottlenecks"]), int(subs["steps"]),
	])


func _sum_character_subs(w: WorldState) -> Dictionary:
	var totals := {"relationships": 0, "jobs": 0, "goals": 0, "info_items": 0, "commitments": 0, "issues": 0, "otc": 0, "strategies": 0, "bottlenecks": 0, "steps": 0}
	for rid in w.characters.get_runtime_ids():
		var ch: Variant = w.characters.get_character(rid)
		if ch == null:
			continue
		var ds: Variant = ch.decision_state
		if ds == null:
			continue
		totals["relationships"] += int(ds.relationships.size())
		totals["jobs"] += int(ds.jobs.size())
		totals["goals"] += int(ds.long_term_goals.size())
		totals["commitments"] += int(ds.commitments.size())
		totals["issues"] += int(ds.issues.size())
		totals["otc"] += int(ds.organization_task_commitments.size())
		totals["strategies"] += int(ds.strategies.size())
		totals["bottlenecks"] += int(ds.bottlenecks.size())
		totals["steps"] += int(ds.rolling_plan_steps.size())
		var cog: Variant = ds.cognition
		if cog != null:
			totals["info_items"] += int(cog.info_items.size())
	return totals


func _sum_org_shop(w: WorldState) -> int:
	var total: int = 0
	for rid in w.organizations.get_runtime_ids():
		var org: Variant = w.organizations.get_organization(rid)
		if org != null:
			total += int(org.shop_listings.size())
	return total


func _dump_issues(mode_label: String, month: int, w: WorldState) -> void:
	var lines: Array[String] = []
	for rid in w.characters.get_runtime_ids():
		var ch: Variant = w.characters.get_character(rid)
		if ch == null:
			continue
		var ds: Variant = ch.decision_state
		if ds == null:
			continue
		for issue: Variant in ds.issues:
			lines.append("M28_ISSUEDUMP|%s|%d|%d|%s|%s|%s" % [
				mode_label, month, int(ch.runtime_id), String(issue.issue_type_id), String(issue.merge_key), String(issue.status),
			])
	lines.sort()
	for line in lines:
		print(line)


func _dump_plunder_inputs(mode_label: String, month: int, w: WorldState, char_id: int) -> void:
	var ch: Variant = w.characters.get_character(char_id)
	if ch == null:
		return
	var ds: Variant = ch.decision_state
	if ds == null:
		return
	var cog: Variant = ds.cognition
	print("M28_PLUNDER_KNOWN %s %d %s" % [mode_label, char_id, _join_ints(cog.known_character_runtime_ids)])
	for info: Variant in cog.info_items:
		print("M28_PLUNDER_INFO %s %d %s subj=%d obj=%d topic=%s" % [
			mode_label, char_id, String(info.kind), int(info.subject_runtime_id), int(info.object_runtime_id), String(info.topic),
		])
	for kid: int in cog.known_character_runtime_ids:
		var owned: Array = Array(w.items.get_items_owned_by(kid))
		var defs: Array[String] = []
		for it: Variant in owned:
			defs.append(String(it.definition_id))
		print("M28_PLUNDER_OWNED %s %d known=%d items=%s" % [mode_label, char_id, kid, "|".join(defs)])


func _trace_char(mode_label: String, month: int, w: WorldState) -> void:
	var ch: Variant = w.characters.get_character(TRACE_CHAR)
	if ch == null:
		printerr("M28_TRACE_CHAR mode=%s month=%d char=%d MISSING" % [mode_label, month, TRACE_CHAR])
		return
	var loc: int = int(ch.location_runtime_id)
	var alive: bool = (String(ch.life_state) == "alive")
	var ds: Variant = ch.decision_state
	var wage_acq: int = -1
	if ds != null:
		var merge_key := "rumor:%d:organization_wage_paid" % TRACE_CHAR
		for info: RefCounted in ds.cognition.info_items:
			if String(info.merge_key) == merge_key:
				wage_acq = int(info.acquired_sim_tick)
				break
	var info_count: int = int(ds.cognition.info_items.size()) if ds != null else -1
	printerr("M28_TRACE_CHAR mode=%s month=%d char=%d loc=%d alive=%s wage_acq=%d info_count=%d" % [
		mode_label, month, TRACE_CHAR, loc, "Y" if alive else "N", wage_acq, info_count,
	])


func _trace_field(mode_label: String, month: int, w: WorldState) -> void:
	var ch: Variant = w.characters.get_character(TRACE_CHAR)
	if ch == null:
		return
	var loc: int = int(ch.location_runtime_id)
	var field: Variant = w.rumor_fields.get_field(loc)
	if field == null:
		printerr("M28_TRACE_FIELD mode=%s month=%d char=%d loc=%d RUMORS=0" % [mode_label, month, TRACE_CHAR, loc])
		return
	var parts: Array[String] = []
	for rumor: Dictionary in field.rumors:
		parts.append("%s:%d" % [String(rumor.get("event_type", "?")), int(rumor.get("sim_tick", 0))])
	printerr("M28_TRACE_FIELD mode=%s month=%d char=%d loc=%d RUMORS=%d %s" % [
		mode_label, month, TRACE_CHAR, loc, field.rumors.size(), "|".join(parts),
	])


func _join_ints(values: Array) -> String:
	var s: Array[String] = []
	for v: Variant in values:
		s.append(str(int(v)))
	return ",".join(s)


## 落盘 canonical 世界态 JSON（仅可变部分，跳过 config 常量字段——它们在两模式间恒等，不参与发散）。
## 用途：跨进程连续(coninuous) vs 读档续跑(resume) 的 canonical JSON 做结构化 diff，
## 精确定位导致哈希分歧的数组（内存插入序 vs 读档恢复序 不一致）。
func _dump_canonical_json(mode: String, w: WorldState) -> void:
	var partial := {
		"characters": w.characters.to_canonical_array(),
		"combat": w.combat_service.to_canonical_array() if w.combat_service != null else [],
		"events": w.event_store.to_canonical_array(),
		"flow": w.flow_state.to_canonical_dict(),
		"hatred_entries": w.hatred_entries.duplicate(true),
		"items": w.items.to_canonical_array(),
		"map": w.map_state.to_canonical_dict(),
		"next_runtime_id": w.runtime_id_allocator.next_runtime_id,
		"organizations": w.organizations.to_canonical_array(),
		"pending_events": w.event_queue.to_canonical_array(),
		"random": w.random_streams.get_authoritative_state_snapshot(),
		"rumor_fields": w.rumor_fields.to_canonical_array() if w.rumor_fields != null else [],
		"traces": w.traces.to_canonical_array() if w.traces != null else [],
		"sim_tick": w.absolute_sim_tick,
		"trade_offers": _canonical_trade_offers(w.trade_offers),
		"pending_divine_commands": _canonical_divine_commands(w.pending_divine_commands),
	}
	var json := CanonicalJsonSerializer.serialize(partial)
	var path := "%s/m28_canonical_%s.json" % [CANONICAL_DUMP_DIR, mode]
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		printerr("M28_ONESHOOT error=canonical_dump_open %s" % path)
		return
	f.store_string(json)
	f.close()
	printerr("M28_DEBUG canonical_dumped mode=%s bytes=%d" % [mode, json.length()])


static func _canonical_trade_offers(source: Array) -> Array:
	var result := source.duplicate(true)
	result.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return int(left.get("runtime_id", 0)) < int(right.get("runtime_id", 0)))
	return result


static func _canonical_divine_commands(commands: Array) -> Array:
	if commands.is_empty():
		return []
	var sorted := commands.duplicate()
	sorted.sort_custom(func(left: Variant, right: Variant) -> bool: return int(left.command_id) < int(right.command_id))
	var result: Array = []
	for cmd: Variant in sorted:
		result.append(cmd.to_canonical_dict())
	return result
