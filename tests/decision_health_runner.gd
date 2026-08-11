extends SceneTree

## 决策健康体检器（常设审计工具，非临时探针）
##
## 存在理由：行为决策系统的病变几乎从不表现为崩溃或报错，而表现为
## 「某条策略静悄悄地从来不被选中」——世界照常运转，只是少了一整类行为。
## 2026-08-08 挑战链断裂、2026-08-09 研习链死锁，都是这一类病，
## 且都是靠人工手捅链路才发现的。本工具把这类病变变成可自动发现的。
##
## 用法：
##   Godot --headless --path . --script "res://tests/decision_health_runner.gd" -- --months=60
##   可选：--seed=271828 --strict（有 finding 时返回码 1）--quiet（只输出 JSON）
##
## 只读：不写权威状态、不碰随机流；仅消费
## character.decision_state.last_decision_explanation.strategy_planning。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const STRATEGY_CSV_PATH := "res://data/tables/planning_strategies.csv"
const PHASES_PER_MONTH: int = 6

# —— 判定阈值（每个都带推导，禁止随手改）——
## 保命置顶分：评分内核 G2 硬地板 EMERGENCY=1000。当胜出者为此分时，
## 该决策是"重伤/濒死保命局"，败者落后 950+ 分不代表结构性碾压——
## 若计入均差，会把常胜策略的 avg_gap 也拉爆（实测 gather_local_resource
## 入选率 39.8% 却因保命局被判 gap=197）。置顶局一律不计入 avg_gap。
const EMERGENCY_SCORE: int = 1000
## 样本地板：候选出场次数低于此值时不下"僵尸"结论，避免小样本误判。
## 取 50：60 月约产生 2300 次决策，出场 50 次≈2% 出场率，低于此已属罕见策略，
## 其"不被选中"更可能是罕见触发而非结构性压制。
const APPEARANCE_FLOOR: int = 50
## 近僵尸线：出场充分却入选率低于 2%。
## 取 2%：研习链死锁被发现时实测入选率 3.0%，已属重病；2% 作为报警线略保守。
const NEAR_ZOMBIE_SELECTION_RATE: float = 0.02
## 结构性碾压线：平均落后胜出者 4 分以上（排除保命置顶局后）。
## 取 4：Pkg-0 新内核正常分数量纲 0–17（W_need≤7.5 × curve≤1 × 域调制≤1.5 ×
## 响应boost≤1.5），多数分差在 0–3；落后 ≥4 ≈ 跨度的 1/4，任何人格/情境扰动
## 基本翻不了盘。旧值 20 基于旧 0–100 分制，在新量纲下永不触发（死阈值）。
const CRUSHED_AVG_GAP: float = 4.0
## 单点堵塞线：某个拒绝原因占全部拒绝的 20% 以上。
## 取 20%：当前共约 20 个拒绝码，均匀分布下每码约 5%；达到 4 倍均值即为异常集中。
const CHOKEPOINT_REJECT_SHARE: float = 0.20
## 行为垄断线：单一策略占全部入选的 25% 以上。
## 取 25%：与"修炼升阶 / 搞资源 / 搞关系"三类软目标 1:1:1 呼应——
## 单条策略吃掉超过四分之一的决策，三类平衡必然已被打破。
const MONOPOLY_SELECTION_SHARE: float = 0.25
## 碾压判定的入选率上限：高频胜出的策略不该被判"被碾压"。
## 均分差只统计败局，当疗伤/特殊议题（+25）胜出时全场都落后很多，
## 会让常胜策略（如 gather_local_resource）也被误报。取 10%：
## 低于此入选率才谈得上"被压制"，否则它本就是场上主力。
const CRUSHED_MAX_SELECTION_RATE: float = 0.10


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var seed: int = 271828
	var months: int = 60
	var strict: bool = false
	var quiet: bool = false
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			seed = int(arg.get_slice("=", 1))
		elif arg.begins_with("--months="):
			months = int(arg.get_slice("=", 1))
		elif arg == "--strict":
			strict = true
		elif arg == "--quiet":
			quiet = true

	var declared: Array[String] = _load_declared_strategies()
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(seed)
	if not errors.is_empty():
		print("DECISION_HEALTH_ERROR " + " | ".join(errors))
		quit(1)
		return
	var world: Variant = session.get_world_state_reference()
	var controller: RefCounted = RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(&"instant") or not controller.run_continuously():
		print("DECISION_HEALTH_ERROR controller_start_failed")
		quit(1)
		return

	var stats: Dictionary = {}  # strategy_id -> 统计聚合
	var reject_hist: Dictionary = {}
	var reject_by_strategy: Dictionary = {}
	var planning_seen: Dictionary = {}
	var decisions: int = 0
	var reject_total: int = 0

	for m: int in range(months):
		for _p: int in range(PHASES_PER_MONTH):
			if not controller.update(0.0):
				print("DECISION_HEALTH_ERROR update_failed_at_month_%d" % m)
				quit(1)
				return
		for cid: int in world.characters.get_runtime_ids():
			var ch: Variant = world.characters.get_character(cid)
			if ch == null or ch.life_state != &"alive":
				continue
			var decision: Variant = ch.decision_state
			var key: String = "%d:%d" % [cid, int(decision.last_planning_month_index)]
			if planning_seen.has(key):
				continue
			planning_seen[key] = true
			var explanation: Dictionary = decision.last_decision_explanation
			if explanation.is_empty() or not explanation.has("strategy_planning"):
				continue
			var sp: Dictionary = explanation["strategy_planning"]
			decisions += 1
			_accumulate_decision(sp, stats, reject_hist, reject_by_strategy)
			reject_total += (sp.get("rejected_candidates", []) as Array).size()

	controller.pause()

	var rows: Array[Dictionary] = _build_rows(stats, declared)
	var findings: Array[Dictionary] = _evaluate(
		rows, reject_hist, reject_by_strategy, reject_total, decisions
	)
	var result := {
		"decisions_sampled": decisions,
		"findings": findings,
		"months": months,
		"reject_reason_top": _top_entries(reject_hist, 12),
		"reject_total": reject_total,
		"seed": seed,
		"strategies": rows,
	}
	if not quiet:
		_print_human_report(rows, findings, reject_hist, reject_total, decisions, months, seed)
	print("DECISION_HEALTH_RESULT " + JSON.stringify(result))
	quit(1 if (strict and not findings.is_empty()) else 0)


## 从单次决策解释中累加每策略的出场/入选/得分/排名/分差。
func _accumulate_decision(
	sp: Dictionary, stats: Dictionary, reject_hist: Dictionary, reject_by_strategy: Dictionary
) -> void:
	var winner: String = String(sp.get("selected_strategy_id", ""))
	for rej: Dictionary in sp.get("rejected_candidates", []):
		var raw_sid: String = String(rej.get("strategy_id", "?"))
		var rc: String = "%s::%s" % [
			raw_sid.replace("strategy_", ""), String(rej.get("reason_code", "?")),
		]
		reject_hist[rc] = int(reject_hist.get(rc, 0)) + 1
		reject_by_strategy[raw_sid] = int(reject_by_strategy.get(raw_sid, 0)) + 1
	var cands: Array = sp.get("candidates", [])
	if cands.is_empty():
		return
	# 排名需全序：分数并列时以 strategy_id 为次级键，避免不稳定排序导致排名漂移。
	var sorted: Array = cands.duplicate()
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var sa := int(a["score"])
		var sb := int(b["score"])
		if sa != sb:
			return sa > sb
		return String(a["strategy_id"]) < String(b["strategy_id"])
	)
	var best_score: int = int(sorted[0]["score"])
	# 保命置顶局（G2 硬地板 EMERGENCY）：败者落后 950+ 分是"保命压全场"，
	# 不是结构性碾压，不参与 avg_gap 统计（排名照记，供观感参考）。
	var is_emergency_round: bool = best_score >= EMERGENCY_SCORE
	for i: int in range(sorted.size()):
		var c: Dictionary = sorted[i]
		var sid: String = String(c["strategy_id"])
		if not stats.has(sid):
			stats[sid] = {
				"appear": 0, "gap_count": 0, "gap_sum": 0,
				"rank_sum": 0, "score_sum": 0, "selected": 0,
			}
		var row: Dictionary = stats[sid]
		row["appear"] = int(row["appear"]) + 1
		row["score_sum"] = int(row["score_sum"]) + int(c["score"])
		row["rank_sum"] = int(row["rank_sum"]) + i + 1
		if sid == winner:
			row["selected"] = int(row["selected"]) + 1
		elif not is_emergency_round:
			row["gap_sum"] = int(row["gap_sum"]) + (best_score - int(c["score"]))
			row["gap_count"] = int(row["gap_count"]) + 1


func _build_rows(stats: Dictionary, declared: Array[String]) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var ids: Array[String] = []
	for sid: String in declared:
		ids.append(sid)
	for sid2: String in stats.keys():
		if not ids.has(sid2):
			ids.append(sid2)
	ids.sort()
	for sid3: String in ids:
		var s: Dictionary = stats.get(sid3, {})
		var appear: int = int(s.get("appear", 0))
		var selected: int = int(s.get("selected", 0))
		var gap_count: int = int(s.get("gap_count", 0))
		rows.append({
			"appear": appear,
			"avg_gap_to_winner": 0.0 if gap_count == 0 else float(s.get("gap_sum", 0)) / float(gap_count),
			"avg_rank": 0.0 if appear == 0 else float(s.get("rank_sum", 0)) / float(appear),
			"avg_score": 0.0 if appear == 0 else float(s.get("score_sum", 0)) / float(appear),
			"selected": selected,
			"selection_rate": 0.0 if appear == 0 else float(selected) / float(appear),
			"strategy_id": sid3,
		})
	return rows


## 病变判定。每条 finding 带 code / severity / 证据，便于登记与追踪。
func _evaluate(
	rows: Array[Dictionary], reject_hist: Dictionary, reject_by_strategy: Dictionary,
	reject_total: int, decisions: int
) -> Array[Dictionary]:
	var findings: Array[Dictionary] = []
	var selection_total: int = 0
	for row: Dictionary in rows:
		selection_total += int(row["selected"])
	for row2: Dictionary in rows:
		var sid: String = String(row2["strategy_id"])
		var appear: int = int(row2["appear"])
		var selected: int = int(row2["selected"])
		if appear == 0:
			# 区分两种"从不成为合法候选"：provider 压根不产出 vs 产出后被合法性闸 100% 毙掉。
			# 前者是配置/产出侧的死配置，后者是链路上的合法性死锁，病因与修法完全不同。
			var rejected_times: int = int(reject_by_strategy.get(sid, 0))
			if rejected_times > 0:
				findings.append({
					"code": "always_rejected",
					"detail": "被 provider 产出 %d 次，但 100%% 被合法性闸拒绝，从未进入评分。" % rejected_times,
					"severity": "P0",
					"strategy_id": sid,
				})
			else:
				findings.append({
					"code": "dead_config",
					"detail": "在 %d 次决策中既未成为候选、也未被拒绝——provider 从不产出它，配置等于死的。" % decisions,
					"severity": "P1",
					"strategy_id": sid,
				})
			continue
		if appear >= APPEARANCE_FLOOR and selected == 0:
			findings.append({
				"code": "zombie_strategy",
				"detail": "出场 %d 次，入选 0 次；平均排名 %.1f，平均落后胜出者 %.1f 分。" % [
					appear, float(row2["avg_rank"]), float(row2["avg_gap_to_winner"]),
				],
				"severity": "P0",
				"strategy_id": sid,
			})
		elif appear >= APPEARANCE_FLOOR and float(row2["selection_rate"]) < NEAR_ZOMBIE_SELECTION_RATE:
			findings.append({
				"code": "near_zombie_strategy",
				"detail": "出场 %d 次，仅入选 %d 次（%.1f%%）；平均落后胜出者 %.1f 分。" % [
					appear, selected, 100.0 * float(row2["selection_rate"]), float(row2["avg_gap_to_winner"]),
				],
				"severity": "P1",
				"strategy_id": sid,
			})
		if (
			appear >= APPEARANCE_FLOOR
			and float(row2["selection_rate"]) < CRUSHED_MAX_SELECTION_RATE
			and float(row2["avg_gap_to_winner"]) >= CRUSHED_AVG_GAP
		):
			findings.append({
				"code": "structurally_crushed",
				"detail": "平均落后胜出者 %.1f 分（≥%.0f）——不是偶然输，是任何情境扰动都翻不了盘。" % [
					float(row2["avg_gap_to_winner"]), CRUSHED_AVG_GAP,
				],
				"severity": "P1",
				"strategy_id": sid,
			})
		if selection_total > 0 and float(selected) / float(selection_total) > MONOPOLY_SELECTION_SHARE:
			findings.append({
				"code": "selection_monopoly",
				"detail": "独占全部入选的 %.1f%%（>%.0f%%），行为分布已被单条策略压垮。" % [
					100.0 * float(selected) / float(selection_total), 100.0 * MONOPOLY_SELECTION_SHARE,
				],
				"severity": "P1",
				"strategy_id": sid,
			})
	for entry: Dictionary in _top_entries(reject_hist, 999):
		if reject_total <= 0:
			break
		var share: float = float(int(entry["count"])) / float(reject_total)
		if share > CHOKEPOINT_REJECT_SHARE:
			findings.append({
				"code": "rejection_chokepoint",
				"detail": "拒绝码 %s 独占全部拒绝的 %.1f%%（%d/%d）——链路在此单点堵死。" % [
					String(entry["key"]), 100.0 * share, int(entry["count"]), reject_total,
				],
				"severity": "P0",
				"strategy_id": String(entry["key"]).get_slice("::", 0),
			})
	return findings


func _top_entries(hist: Dictionary, limit: int) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	for key: String in hist.keys():
		entries.append({"count": int(hist[key]), "key": key})
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ca := int(a["count"])
		var cb := int(b["count"])
		if ca != cb:
			return ca > cb
		return String(a["key"]) < String(b["key"])
	)
	return entries.slice(0, mini(limit, entries.size()))


func _load_declared_strategies() -> Array[String]:
	# Pkg-0 后 CSV 已删 base_score 列；此处只需声明表里的策略 id 集合，
	# 用于把"从未产出"的策略也纳入报表（dead_config 判定）。
	var result: Array[String] = []
	var file := FileAccess.open(STRATEGY_CSV_PATH, FileAccess.READ)
	if file == null:
		return result
	var header: PackedStringArray = file.get_csv_line()
	var id_index: int = -1
	for i: int in range(header.size()):
		var name: String = header[i].strip_edges().trim_prefix("\ufeff")
		if name == "strategy_id":
			id_index = i
			break
	while not file.eof_reached():
		var line: PackedStringArray = file.get_csv_line()
		if id_index < 0 or line.size() <= id_index or line[id_index].strip_edges().is_empty():
			continue
		result.append(line[id_index].strip_edges())
	file.close()
	return result


func _print_human_report(
	rows: Array[Dictionary], findings: Array[Dictionary], reject_hist: Dictionary,
	reject_total: int, decisions: int, months: int, seed: int
) -> void:
	print("=== 决策健康体检 seed=%d months=%d decisions=%d ===" % [seed, months, decisions])
	print("%-46s %6s %7s %7s %7s %7s" % ["策略", "出场", "入选", "入选率", "均排名", "均分差"])
	var ordered: Array[Dictionary] = rows.duplicate()
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var sa := int(a["selected"])
		var sb := int(b["selected"])
		if sa != sb:
			return sa > sb
		return String(a["strategy_id"]) < String(b["strategy_id"])
	)
	for row: Dictionary in ordered:
		print("%-46s %6d %7d %6.1f%% %7.1f %7.1f" % [
			String(row["strategy_id"]), int(row["appear"]),
			int(row["selected"]), 100.0 * float(row["selection_rate"]),
			float(row["avg_rank"]), float(row["avg_gap_to_winner"]),
		])
	print("--- 拒绝原因 TOP（合计 %d）---" % reject_total)
	for entry: Dictionary in _top_entries(reject_hist, 10):
		var share: float = 0.0 if reject_total <= 0 else 100.0 * float(int(entry["count"])) / float(reject_total)
		print("  %-62s %6d  %5.1f%%" % [String(entry["key"]), int(entry["count"]), share])
	if findings.is_empty():
		print("--- 结论：未发现决策链病变 ---")
		return
	print("--- 发现 %d 处病变 ---" % findings.size())
	for finding: Dictionary in findings:
		print("  [%s] %s %s" % [
			String(finding["severity"]), String(finding["code"]), String(finding["strategy_id"]),
		])
		print("        %s" % String(finding["detail"]))
