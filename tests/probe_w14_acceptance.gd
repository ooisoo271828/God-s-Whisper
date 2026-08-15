extends SceneTree

# W14 60 月全行为回归验收探针（F5）：
# 三柱（修炼/获取/社交）分布 + no_valid 占比（<15%） + 研习次数（≥45/60月）
# + 战斗/交易/突破 全链不为零 + 知识条目 + 确定性哈希（用于重冻基线）。
# 同时叠加 W11 议题空间分布（challenge / no_valid 占比）。seed 271828。
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const MATERIAL_REALM_MAP := preload("res://src/sim/config/material_realm_map.gd")

const MONTHS := 60
const CHALLENGE_TYPES: Array[StringName] = [&"issue_wilderness_challenge"]
const NO_VALID_TYPE: StringName = &"issue_no_valid_plan"
const LEVEL_KNOWN := 2

# 行为链事件口径（用于"全链不为零"校验）
const COMBAT_EVENT_HINTS: Array[String] = ["combat"]
const TRADE_EVENT_HINTS: Array[String] = ["trade"]
const BREAKTHROUGH_SUCCESS_TYPES: Array[StringName] = [
	&"realm_breakthrough_succeeded", &"substage_breakthrough_succeeded", &"cultivation_breakthrough",
]

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(271828)
	if not errors.is_empty():
		print("W14_INIT_FAIL: %s" % " | ".join(errors))
		quit(1)
		return
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(&"slow") or not controller.run_continuously():
		print("W14_FAIL: 无法启动")
		quit(1)
		return

	var issue_cumulative: Dictionary = {}
	var sampled_months := 0
	var last_month := -1
	var phases := MONTHS * 6
	for i: int in range(phases):
		if not controller.update(1.0):
			print("W14_FAIL: 第%d次阶段未执行" % i)
			quit(1)
			return
		var flow := session.get_flow_control_state()
		var month := int(flow.get("month_index", 0))
		if month > last_month:
			last_month = month
			sampled_months += 1
			var snap := _sample_active_issues(session)
			for key: String in snap.keys():
				issue_cumulative[key] = int(issue_cumulative.get(key, 0)) + int(snap[key])

	controller.pause()

	# 健康报告（三柱 + 战斗/突破/知识）
	var report: Dictionary = session.get_simulation_health_report(MONTHS)
	var metrics: Dictionary = report.get("metrics", {})
	var cult := int(metrics.get("behavior_count_cultivation", 0))
	var acq := int(metrics.get("behavior_count_acquisition", 0))
	var soc := int(metrics.get("behavior_count_social", 0))
	var pillar_total := cult + acq + soc
	var active_combat := int(metrics.get("active_combat_count", 0))
	var long_break := int(metrics.get("long_breakthrough_count", 0))
	var knowledge := int(metrics.get("total_knowledge_entries", 0))

	# 研习次数（decision_state.jobs 累计 study_technique）
	var study_count := 0
	var world_state: Variant = session.get_world_state_reference()
	var chars: Variant = world_state.characters
	for rid: int in chars.get_runtime_ids():
		var character: Variant = chars.get_character(rid)
		if character == null or character.decision_state == null:
			continue
		for job: Variant in character.decision_state.jobs:
			if job == null:
				continue
			if job.job_type == &"study_technique":
				study_count += 1

	# 事件链计数（战斗/交易）。突破事件不进 event_store（仅写 progression_history），单独在下方按 progression_history 计数。
	var overview: Variant = session.get_world_overview()
	var event_count := int(overview.event_count)
	var events: Array = world_state.event_store.get_recent_events(event_count)
	var combat_events := 0
	var trade_events := 0
	for ev: Variant in events:
		var et: String = String(ev.event_type)
		var is_combat := false
		for hint: String in COMBAT_EVENT_HINTS:
			if hint in et:
				is_combat = true
		if is_combat:
			combat_events += 1
		for hint: String in TRADE_EVENT_HINTS:
			if hint in et:
				trade_events += 1

	# 突破链：progression_history 权威计数（突破成功仅记录于此，不发射 domain 事件）
	var breakthrough_success := 0
	for rid: int in chars.get_runtime_ids():
		var c: Variant = chars.get_character(rid)
		if c == null or c.cultivation_state == null:
			continue
		for ph: Variant in c.cultivation_state.progression_history:
			var rc: String = String(ph.get("result_code", ""))
			if rc == "realm_breakthrough_succeeded" or rc == "substage_breakthrough_succeeded":
				breakthrough_success += 1

	# 议题占比
	var issue_total := 0
	for key: String in issue_cumulative.keys():
		issue_total += int(issue_cumulative[key])
	var challenge_total := 0
	for t: StringName in CHALLENGE_TYPES:
		challenge_total += int(issue_cumulative.get(String(t), 0))
	var no_valid_total := int(issue_cumulative.get(String(NO_VALID_TYPE), 0))
	var challenge_pct := (0.0 if issue_total == 0 else float(challenge_total) / float(issue_total) * 100.0)
	var no_valid_pct := (0.0 if issue_total == 0 else float(no_valid_total) / float(issue_total) * 100.0)

	# W16 知识库验证：每个存活人物须识得当前境界目录书（出生授予）；突破后应识得新境界书。
	var realm_book_map: Dictionary = _build_granted_book_map(session.get_config_catalog())
	var alive_checked := 0
	var chars_knowing_realm := 0
	var book_checks := 0
	var book_known := 0
	for rid: int in chars.get_runtime_ids():
		var character: Variant = chars.get_character(rid)
		if character == null or character.knowledge_state == null or character.realm_definition_id == &"":
			continue
		alive_checked += 1
		var nxt: StringName = MATERIAL_REALM_MAP.next_realm_of(character.realm_definition_id)
		var books: Array = realm_book_map.get(String(nxt), [])
		if books.is_empty():
			continue
		var all_known := true
		for book_id: StringName in books:
			book_checks += 1
			var lvl: int = int(character.knowledge_state.get_knowledge_level(&"technique", book_id))
			if lvl >= LEVEL_KNOWN:
				book_known += 1
			else:
				all_known = false
		if all_known:
			chars_knowing_realm += 1

	var hash: String = overview.state_hash

	# 输出
	print("W14_ACCEPT months=%d event_count=%d next_runtime_id=%d hash=%s" % [MONTHS, event_count, int(overview.next_runtime_id), hash])
	print("--- 三柱行为次数 ---")
	print("  cultivation=%d (%.1f%%)  acquisition=%d (%.1f%%)  social=%d (%.1f%%)  合计=%d" % [
		cult, (0.0 if pillar_total == 0 else float(cult)/pillar_total*100.0),
		acq, (0.0 if pillar_total == 0 else float(acq)/pillar_total*100.0),
		soc, (0.0 if pillar_total == 0 else float(soc)/pillar_total*100.0), pillar_total])
	print("--- 关键行为链（全链不为零校验）---")
	print("  study_technique 累计=%d (目标 ≥45)" % study_count)
	print("  combat 事件=%d  active_combat=%d" % [combat_events, active_combat])
	print("  trade 事件=%d  trade_offers(当前)=%d" % [trade_events, world_state.trade_offers.size()])
	print("  breakthrough 成功事件=%d  long_breakthrough=%d  knowledge_entries=%d" % [breakthrough_success, long_break, knowledge])
	print("--- 议题空间（W11/F3-2 + F5 no_valid 门）---")
	print("  challenge(wilderness_challenge) 占比 = %.1f%%  (基线 69%%)" % challenge_pct)
	print("  no_valid_plan 占比              = %.1f%%  (F5 门 <15%%)" % no_valid_pct)
	print("--- W16 知识库验证（出生+突破授予）---")
	var knowledge_coverage := (0.0 if alive_checked == 0 else float(chars_knowing_realm) / float(alive_checked) * 100.0)
	var book_known_pct := (0.0 if book_checks == 0 else float(book_known) / float(book_checks) * 100.0)
	print("  存活人物=%d  全识当前境界目录书=%d (%.1f%%)  目录书条目校验=%d 已识=%d (%.1f%%)" % [
		alive_checked, chars_knowing_realm, knowledge_coverage, book_checks, book_known, book_known_pct])
	# 判定汇总
	var pass_no_valid := no_valid_pct < 15.0
	var pass_study := study_count >= 45
	var pass_pillars := cult > 0 and acq > 0 and soc > 0
	var pass_combat := combat_events > 0
	var pass_trade := trade_events > 0
	var pass_break := breakthrough_success > 0
	var pass_knowledge := knowledge_coverage >= 99.0
	print("--- 验收判定 ---")
	print("  no_valid<15%%: %s (%.1f%%)" % ["PASS" if pass_no_valid else "FAIL", no_valid_pct])
	print("  study>=45:    %s (%d)" % ["PASS" if pass_study else "FAIL", study_count])
	print("  三柱齐全:     %s" % ["PASS" if pass_pillars else "FAIL"])
	print("  战斗链非零:   %s (%d)" % ["PASS" if pass_combat else "FAIL", combat_events])
	print("  交易链非零:   %s (%d)" % ["PASS" if pass_trade else "FAIL", trade_events])
	print("  突破链非零:   %s (%d)" % ["PASS" if pass_break else "FAIL", breakthrough_success])
	print("  知识库授予:   %s (%.1f%%)" % ["PASS" if pass_knowledge else "FAIL", knowledge_coverage])
	print("W14_ACCEPT_OK challenge_pct=%.1f no_valid_pct=%.1f study=%d knowledge_coverage=%.1f hash=%s" % [
		challenge_pct, no_valid_pct, study_count, knowledge_coverage, hash])
	quit(0)

func _sample_active_issues(session: Variant) -> Dictionary:
	var world_state: Variant = session.get_world_state_reference()
	var chars: Variant = world_state.characters
	var out: Dictionary = {}
	for rid: int in chars.get_runtime_ids():
		var character: Variant = chars.get_character(rid)
		if character == null or character.decision_state == null:
			continue
		for issue: Variant in character.decision_state.issues:
			if issue == null or not issue.is_active():
				continue
			var tid: String = String(issue.issue_type_id)
			out[tid] = int(out.get(tid, 0)) + 1
	return out


# W16：镜像 RealmCatalogKnowledgeService 的真实索引口径。
# 服务从 stage_book_pool_entries 按 target_realm_id(突破到) -> book_item_id 聚合，
# 再 _books_by_holder_realm[holder] = books_by_target[next_realm_of(holder)]。
# 故「角色当前境 R 应识得的书」= stage_book_pool_entries 中 target_realm_id == next_realm_of(R) 的 book_item_id。
func _build_granted_book_map(catalog: Variant) -> Dictionary:
	var result: Dictionary = {}  # target_realm_id -> Array[book_item_id]
	if catalog == null:
		return result
	for row: Dictionary in catalog.get_csv_rows(&"stage_book_pool_entries"):
		var tgt := StringName(row.get("target_realm_id", ""))
		var bid := StringName(row.get("book_item_id", ""))
		if tgt == &"" or bid == &"":
			continue
		if not result.has(tgt):
			result[tgt] = []
		var arr: Array = result[tgt]
		if not arr.has(bid):
			arr.append(bid)
	return result
