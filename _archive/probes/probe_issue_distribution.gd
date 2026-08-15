extends SceneTree

# W11 议题空间平衡检查（F3-2）探针：
# 跨月统计各议题类型占比（活跃议题口径），评估 challenge（wilderness_challenge）是否仍失衡主导，
# 并叠加 no_valid 占比（F5 门：<15%）与健康度。对齐 60 月窗口（seed 271828）。
const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")

const MONTHS := 60
# challenge 类议题（已知野外挑战机会）——F3-2 重点关注失衡项
const CHALLENGE_TYPES: Array[StringName] = [&"issue_wilderness_challenge"]
# no_valid 占比门（F5）
const NO_VALID_TYPE: StringName = &"issue_no_valid_plan"

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(271828)
	if not errors.is_empty():
		print("PROBE_INIT_FAIL: %s" % " | ".join(errors))
		quit(1)
		return
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(&"slow") or not controller.run_continuously():
		print("PROBE_FAIL: 无法启动")
		quit(1)
		return

	# 累计分布（跨月加总，time-weighted）与末月快照
	var cumulative: Dictionary = {}      # StringName -> int（跨月加总活跃议题数）
	var last_snapshot: Dictionary = {}    # 末月快照
	var sampled_months := 0
	var last_month := -1

	var phases := MONTHS * 6
	for i: int in range(phases):
		if not controller.update(1.0):
			print("PROBE_FAIL: 第%d次阶段未执行" % i)
			quit(1)
			return
		var flow := session.get_flow_control_state()
		var month := int(flow.get("month_index", 0))
		if month > last_month:
			# 跨入新月：采样一次活跃议题分布（month 边界时议题最完整）
			last_month = month
			sampled_months += 1
			var snap := _sample_active_issues(session)
			last_snapshot = snap
			for key: String in snap.keys():
				cumulative[key] = int(cumulative.get(key, 0)) + int(snap[key])

	controller.pause()

	# 汇总输出
	var total_all := 0
	for key: String in cumulative.keys():
		total_all += int(cumulative[key])
	var challenge_total := 0
	for t: StringName in CHALLENGE_TYPES:
		challenge_total += int(cumulative.get(String(t), 0))
	var no_valid_total := int(cumulative.get(String(NO_VALID_TYPE), 0))

	print("PROBE_ISSUE_DIST months=%d sampled=%d total_active_issue_months=%d" % [MONTHS, sampled_months, total_all])
	print("--- 跨月累计分布（活跃议题数，按降序）---")
	var sorted_keys := cumulative.keys()
	sorted_keys.sort_custom(func(a: String, b: String) -> bool: return int(cumulative[a]) > int(cumulative[b]))
	for key: String in sorted_keys:
		var c := int(cumulative[key])
		var pct := (0.0 if total_all == 0 else float(c) / float(total_all) * 100.0)
		var avg_per_month := (0.0 if sampled_months == 0 else float(c) / float(sampled_months))
		print("  %-28s %6d  %5.1f%%  avg/月 %5.2f" % [key, c, pct, avg_per_month])
	print("--- 关键占比 ---")
	var challenge_pct := (0.0 if total_all == 0 else float(challenge_total) / float(total_all) * 100.0)
	var no_valid_pct := (0.0 if total_all == 0 else float(no_valid_total) / float(total_all) * 100.0)
	print("  challenge(wilderness_challenge) 占比 = %.1f%%  (F3-2 关注：基线 69%%)" % challenge_pct)
	print("  no_valid_plan 占比              = %.1f%%  (F5 门：<15%%)" % no_valid_pct)
	print("--- 末月快照（month=%d）---" % last_month)
	var snap_total := 0
	for key: String in last_snapshot.keys():
		snap_total += int(last_snapshot[key])
	var snap_sorted := last_snapshot.keys()
	snap_sorted.sort_custom(func(a: String, b: String) -> bool: return int(last_snapshot[a]) > int(last_snapshot[b]))
	for key: String in snap_sorted:
		var c := int(last_snapshot[key])
		var pct := (0.0 if snap_total == 0 else float(c) / float(snap_total) * 100.0)
		print("  %-28s %4d  %5.1f%%" % [key, c, pct])
	print("PROBE_ISSUE_DIST_OK challenge_pct=%.1f no_valid_pct=%.1f" % [challenge_pct, no_valid_pct])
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
