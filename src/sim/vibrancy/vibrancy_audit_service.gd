class_name VibrancyAuditService
extends RefCounted

# 世界鲜活度审计：从 SimulationSession 只读查询接口采集 7 维指标。
# 不触碰权威状态，不改变状态哈希。判定"鲜活修仙小镇 vs 僵尸机器人牧场"。

const HOURS_PER_STANDARD_MONTH: int = 30 * 24
const MAX_TRAJECTORY_CHARACTERS: int = 3


func build_report(session: RefCounted, months: int, character_count: int = 40) -> Dictionary:
	var report := {
		"schema_version": "vibrancy-v1",
		"observed_months": months,
		"world_seed": _world_seed(session),
		"metrics": {},
		"characters": [] as Array[Dictionary],
		"trajectories": [] as Array[Dictionary],
		"findings": [] as Array[String],
	}
	if session == null:
		(report["findings"] as Array[String]).append("会话为空，无法审计。")
		return report
	var overview: RefCounted = session.get_world_overview()
	report["world_seed"] = overview.world_seed
	_collect_diversity(session, months, report)
	_collect_differentiation(session, report, months)
	_collect_social(session, report)
	_collect_temporal(session, months, report)
	_collect_narrative(session, months, report)
	_collect_growth(session, report)
	_collect_territory(session, report)
	_collect_robots(session, months, report)
	_collect_trajectories(session, months, report, character_count)
	return report


func format_markdown(report: Dictionary) -> String:
	var m: Dictionary = report.get("metrics", {})
	var lines: Array[String] = [
		"# 世界鲜活度评估报告",
		"",
		"> 种子：%s；观察窗口：%d 个月" % [str(report.get("world_seed", 0)), int(report.get("observed_months", 0))],
		"",
		"## A. 行为多样性（活着 vs 机械）",
		"- 人均行为类型数：%.2f；平均熵：%.3f；全局Top1行为占比：%.1f%%" % [
			float(m.get("avg_behavior_types_per_character", 0.0)), float(m.get("avg_behavior_entropy", 0.0)),
			100.0 * float(m.get("global_top1_behavior_ratio", 0.0)),
		],
		"- 行为类型全局分布：%s" % str(m.get("global_behavior_distribution", {})),
		"",
		"## B. 人物差异化（有性格 vs 复制人）",
		"- 高风险组主导行为：%s；低风险组主导行为：%s" % [
			str(m.get("high_risk_dominant", "-")), str(m.get("low_risk_dominant", "-")),
		],
		"- 不同道途主导行为差异：%s" % str(m.get("path_dominant_behaviors", {})),
		"",
		"## C. 社会交织（社群 vs 孤岛）",
		"- 人均社交行为：%.2f；人均定向关系：%.1f；人均见闻：%.1f" % [
			float(m.get("avg_social_actions_per_character", 0.0)), float(m.get("avg_relationships_per_character", 0.0)),
			float(m.get("avg_rumors_heard_per_character", 0.0)),
		],
		"- 传播场：%d 个，传闻 %d 条" % [int(m.get("rumor_field_count", 0)), int(m.get("total_rumors_in_fields", 0))],
		"",
		"## D. 时空演化（有剧情 vs 静态循环）",
		"- 人均移动行为：%.2f；前半段行为类型数：%d；后半段行为类型数：%d" % [
			float(m.get("avg_move_actions_per_character", 0.0)), int(m.get("first_half_behavior_types", 0)),
			int(m.get("second_half_behavior_types", 0)),
		],
		"- 人口变化：%d → %d；死亡 %d；补员 %d" % [
			int(m.get("population_start", 0)), int(m.get("population_end", 0)),
			int(m.get("death_count", 0)), int(m.get("recruitment_batch_count", 0)),
		],
		"",
		"## E. 事件叙事性（像故事 vs 流水账）",
		"- 世界要闻：%d 条（critical %d / important %d）；重要事件类型：%s" % [
			int(m.get("feed_entry_count", 0)), int(m.get("feed_critical_count", 0)), int(m.get("feed_important_count", 0)),
			str(m.get("feed_important_types", {})),
		],
		"",
		"## F. 成长真实性（有进展 vs 原地打转）",
		"- 修为：均值 %.0f / 最高 %d（满 10000）；突破历史总条目 %d；功法掌握人数 %d；知识条目 %d" % [
			float(m.get("avg_cultivation_progress", 0.0)), int(m.get("max_cultivation_progress", 0)),
			int(m.get("total_progression_history_entries", 0)), int(m.get("technique_mastered_count", 0)),
			int(m.get("total_knowledge_entries", 0)),
		],
		"",
		"## F+. 领地与宗门扩张",
		"- 总领地格：%d；领地扩张事件：%d；各宗门领地：%s" % [
			int(m.get("total_territory_cells", 0)), int(m.get("territory_claimed_count", 0)),
			str(m.get("territory_per_organization", {})),
		],
		"",
		"## G. 机器人特征（硬伤）",
		"- 单一行为锁死人物：%d；活动极少人物：%d；移动占比过高人物：%d" % [
			int(m.get("locked_single_behavior_count", 0)), int(m.get("near_inactive_count", 0)),
			int(m.get("excessive_mover_count", 0)),
		],
		"",
		"## 重点人物轨迹摘录",
	]
	for trajectory: Dictionary in report.get("trajectories", []):
		lines.append("")
		lines.append("### %s（%s · %s）" % [trajectory.get("name", "?"), trajectory.get("realm", "?"), trajectory.get("path", "?")])
		lines.append("- 行为序列：%s" % str(trajectory.get("behavior_sequence", [])))
		lines.append("- 修为 %d → %d；关系 %d；见闻 %d" % [
			int(trajectory.get("progress_start", 0)), int(trajectory.get("progress_end", 0)),
			int(trajectory.get("relationships", 0)), int(trajectory.get("rumors", 0)),
		])
	lines.append("")
	lines.append("## 发现与结论")
	lines.append("")
	var findings: Array = report.get("findings", [])
	if findings.is_empty():
		lines.append("- 暂无自动发现。")
	else:
		for finding: Variant in findings:
			lines.append("- %s" % String(finding))
	lines.append("")
	return "\n".join(lines) + "\n"


func _world_seed(session: RefCounted) -> int:
	if session == null:
		return 0
	var overview: RefCounted = session.get_world_overview()
	return 0 if overview == null else overview.world_seed


# ---- A. 行为多样性 ----
func _collect_diversity(session: RefCounted, months: int, report: Dictionary) -> void:
	var m: Dictionary = report["metrics"]
	var global_type_counts: Dictionary = {}
	var total_type_count := 0
	var total_entropy := 0.0
	var character_count := 0
	for summary: RefCounted in session.get_character_summaries():
		var history: RefCounted = session.get_character_activity_history(summary.runtime_id, months)
		if history == null:
			continue
		var type_counts: Dictionary = {}
		for entry: Dictionary in history.entries:
			var job_type := String(entry.get("job_type", "unknown"))
			type_counts[job_type] = int(type_counts.get(job_type, 0)) + 1
			global_type_counts[job_type] = int(global_type_counts.get(job_type, 0)) + 1
		character_count += 1
		total_type_count += type_counts.size()
		total_entropy += _entropy(type_counts)
	m["character_sampled_count"] = character_count
	m["avg_behavior_types_per_character"] = 0.0 if character_count == 0 else float(total_type_count) / float(character_count)
	m["avg_behavior_entropy"] = 0.0 if character_count == 0 else total_entropy / float(character_count)
	m["global_behavior_distribution"] = global_type_counts.duplicate(true)
	var total_actions := 0
	var top1_ratio := 0.0
	if not global_type_counts.is_empty():
		var best := 0
		for count: Variant in global_type_counts.values():
			total_actions += int(count)
			best = maxi(best, int(count))
		top1_ratio = float(best) / float(maxi(1, total_actions))
	m["global_top1_behavior_ratio"] = top1_ratio


# ---- B. 人物差异化 ----
func _collect_differentiation(session: RefCounted, report: Dictionary, months: int) -> void:
	var m: Dictionary = report["metrics"]
	var high_risk: Dictionary = {}
	var low_risk: Dictionary = {}
	var path_behaviors: Dictionary = {}
	for summary: RefCounted in session.get_character_summaries():
		var detail: RefCounted = session.get_character_detail(summary.runtime_id)
		if detail == null:
			continue
		var history: RefCounted = session.get_character_activity_history(summary.runtime_id, months)
		var job_type := _history_dominant_job_type(history)
		if job_type.is_empty():
			continue
		var risk: int = int(detail.personality_effective.get("risk_taking", 50))
		var target: Variant = null
		if risk >= 60:
			target = high_risk
		elif risk <= 40:
			target = low_risk
		if target != null:
			target[job_type] = int(target.get(job_type, 0)) + 1
		var path := String(summary.path_display_name)
		if not path_behaviors.has(path):
			path_behaviors[path] = {}
		(path_behaviors[path] as Dictionary)[job_type] = int((path_behaviors[path] as Dictionary).get(job_type, 0)) + 1
	m["high_risk_dominant"] = _top_key(high_risk)
	m["low_risk_dominant"] = _top_key(low_risk)
	m["path_dominant_behaviors"] = {}
	var path_behaviors_out: Dictionary = m["path_dominant_behaviors"]
	for path: Variant in path_behaviors.keys():
		path_behaviors_out[path] = _top_key(path_behaviors[path])


# ---- C. 社会交织 ----
func _collect_social(session: RefCounted, report: Dictionary) -> void:
	var m: Dictionary = report["metrics"]
	var total_social := 0
	var total_relationships := 0
	var total_rumors := 0
	var character_count := 0
	for summary: RefCounted in session.get_character_summaries():
		var detail: RefCounted = session.get_character_detail(summary.runtime_id)
		if detail == null:
			continue
		total_social += int(detail.social_interaction_count)
		total_relationships += int(detail.relationship_count)
		total_rumors += int(detail.known_character_runtime_ids.size())
		character_count += 1
	m["avg_social_actions_per_character"] = 0.0 if character_count == 0 else float(total_social) / float(character_count)
	m["avg_relationships_per_character"] = 0.0 if character_count == 0 else float(total_relationships) / float(character_count)
	m["avg_rumors_heard_per_character"] = 0.0 if character_count == 0 else float(total_rumors) / float(character_count)
	var world: Variant = session.get_world_state_reference() if session.has_method("get_world_state_reference") else null
	m["rumor_field_count"] = 0
	m["total_rumors_in_fields"] = 0
	if world != null and world.rumor_fields != null:
		m["rumor_field_count"] = world.rumor_fields.get_all_fields().size()
		var total := 0
		for field: Variant in world.rumor_fields.get_all_fields():
			total += field.get_recent_rumors(64).size()
		m["total_rumors_in_fields"] = total


# ---- D. 时空演化 ----
func _collect_temporal(session: RefCounted, months: int, report: Dictionary) -> void:
	var m: Dictionary = report["metrics"]
	var total_move := 0
	var first_types: Dictionary = {}
	var second_types: Dictionary = {}
	var character_count := 0
	for summary: RefCounted in session.get_character_summaries():
		var history: RefCounted = session.get_character_activity_history(summary.runtime_id, months)
		if history == null:
			continue
		var half_tick: int = _midpoint_tick(history)
		for entry: Dictionary in history.entries:
			var job_type := String(entry.get("job_type", "unknown"))
			if job_type == "move":
				total_move += 1
			if int(entry.get("sim_tick", 0)) < half_tick:
				first_types[job_type] = true
			else:
				second_types[job_type] = true
		character_count += 1
	m["avg_move_actions_per_character"] = 0.0 if character_count == 0 else float(total_move) / float(character_count)
	m["first_half_behavior_types"] = first_types.size()
	m["second_half_behavior_types"] = second_types.size()
	m["population_end"] = session.get_character_summaries().size()
	m["death_count"] = 0
	m["recruitment_batch_count"] = 0
	var world: Variant = session.get_world_state_reference() if session.has_method("get_world_state_reference") else null
	if world != null:
		var dead := 0
		for id: int in world.characters.get_runtime_ids():
			if world.characters.get_character(id).life_state == &"dead":
				dead += 1
		m["death_count"] = dead
		m["recruitment_batch_count"] = world.recruitment_batch_count


# ---- E. 事件叙事性 ----
func _collect_narrative(session: RefCounted, months: int, report: Dictionary) -> void:
	var m: Dictionary = report["metrics"]
	var feed: RefCounted = session.get_world_event_feed(months)
	m["feed_entry_count"] = feed.entries.size()
	m["feed_critical_count"] = feed.critical_count
	m["feed_important_count"] = feed.important_count
	var important_types: Dictionary = {}
	for entry: Dictionary in feed.entries:
		if StringName(entry.get("importance", "general")) != &"general":
			var t := String(entry.get("job_type", entry.get("result_code", "?")))
			important_types[t] = int(important_types.get(t, 0)) + 1
	m["feed_important_types"] = important_types


# ---- F. 成长真实性 ----
func _collect_growth(session: RefCounted, report: Dictionary) -> void:
	var m: Dictionary = report["metrics"]
	var total_progress := 0
	var max_progress := 0
	var total_history := 0
	var mastered := 0
	var total_knowledge := 0
	var character_count := 0
	for summary: RefCounted in session.get_character_summaries():
		var detail: RefCounted = session.get_character_detail(summary.runtime_id)
		if detail == null:
			continue
		total_progress += int(detail.cultivation_progress_to_next_realm)
		max_progress = maxi(max_progress, int(detail.cultivation_progress_to_next_realm))
		total_history += int(detail.progression_history.size())
		if not detail.mastered_chapter_ids.is_empty():
			mastered += 1
		total_knowledge += int(detail.history_footprints.size())
		character_count += 1
	m["avg_cultivation_progress"] = 0.0 if character_count == 0 else float(total_progress) / float(character_count)
	m["max_cultivation_progress"] = max_progress
	m["total_progression_history_entries"] = total_history
	m["technique_mastered_count"] = mastered
	m["total_knowledge_entries"] = total_knowledge


# ---- 领地与宗门扩张 ----
func _collect_territory(session: RefCounted, report: Dictionary) -> void:
	var m: Dictionary = report["metrics"]
	var world: Variant = session.get_world_state_reference() if session.has_method("get_world_state_reference") else null
	var org_territories: Dictionary = {}
	var total_territory := 0
	if world != null:
		for org_id: int in world.organizations.get_runtime_ids():
			var org: Variant = world.organizations.get_organization(org_id)
			if org == null:
				continue
			org_territories[org.display_name] = org.territory_cell_runtime_ids.size()
			total_territory += org.territory_cell_runtime_ids.size()
	m["territory_per_organization"] = org_territories
	m["total_territory_cells"] = total_territory
	# 领地扩张事件统计
	var claimed_events := 0
	var territory_event_types := {}
	if world != null:
		for event in world.event_store.to_canonical_array():
			var et := String(event.get("event_type", ""))
			if et == "territory_claimed":
				claimed_events += 1
				var org_display := str(event.get("structured_payload", {}).get("organization_runtime_id", "?"))
				territory_event_types[et] = int(territory_event_types.get(et, 0)) + 1
	m["territory_claimed_count"] = claimed_events
	m["territory_event_types"] = territory_event_types


# ---- G. 机器人特征 ----
func _collect_robots(session: RefCounted, months: int, report: Dictionary) -> void:
	var m: Dictionary = report["metrics"]
	var locked := 0
	var near_inactive := 0
	var excessive_mover := 0
	for summary: RefCounted in session.get_character_summaries():
		var history: RefCounted = session.get_character_activity_history(summary.runtime_id, months)
		if history == null:
			continue
		var type_counts: Dictionary = {}
		var total := 0
		for entry: Dictionary in history.entries:
			var job_type := String(entry.get("job_type", "unknown"))
			type_counts[job_type] = int(type_counts.get(job_type, 0)) + 1
			total += 1
		if total >= 6 and type_counts.size() <= 1:
			locked += 1
		if total <= 1:
			near_inactive += 1
		var move_ratio := float(type_counts.get("move", 0)) / float(maxi(1, total))
		if total >= 6 and move_ratio > 0.60:
			excessive_mover += 1
	m["locked_single_behavior_count"] = locked
	m["near_inactive_count"] = near_inactive
	m["excessive_mover_count"] = excessive_mover


# ---- 重点人物轨迹 ----
func _collect_trajectories(session: RefCounted, months: int, report: Dictionary, character_count: int) -> void:
	var candidates: Array[RefCounted] = []
	for summary: RefCounted in session.get_character_summaries():
		candidates.append(summary)
	candidates.sort_custom(func(a: RefCounted, b: RefCounted) -> bool:
		return a.runtime_id < b.runtime_id
	)
	var selected: Array[RefCounted] = []
	for i: int in range(candidates.size()):
		if selected.size() >= character_count:
			break
		selected.append(candidates[i])
	var trajectories: Array = report["trajectories"]
	for summary: RefCounted in selected:
		var detail: RefCounted = session.get_character_detail(summary.runtime_id)
		if detail == null:
			continue
		var history: RefCounted = session.get_character_activity_history(summary.runtime_id, months)
		var sequence: Array[String] = []
		var progress_start := 0
		var progress_end := 0
		if history != null:
			var types: Array[String] = []
			for entry: Dictionary in history.entries:
				var t := String(entry.get("job_type", "?"))
				if types.is_empty() or types[-1] != t:
					types.append(t)
			sequence = types
		progress_end = int(detail.cultivation_progress_to_next_realm)
		trajectories.append({
			"name": summary.display_name,
			"realm": summary.realm_display_name,
			"path": summary.path_display_name,
			"behavior_sequence": sequence,
			"progress_start": progress_start,
			"progress_end": progress_end,
			"relationships": int(detail.relationship_count),
			"rumors": int(detail.known_character_runtime_ids.size()),
		})


# ---- 工具函数 ----
func _entropy(counts: Dictionary) -> float:
	var total := 0.0
	for count: Variant in counts.values():
		total += float(int(count))
	if total <= 0.0:
		return 0.0
	var entropy := 0.0
	for count: Variant in counts.values():
		var p := float(int(count)) / total
		entropy -= p * log(p) / log(2.0)
	return entropy


func _history_dominant_job_type(history: RefCounted) -> String:
	if history == null or history.entries.is_empty():
		return ""
	var counts: Dictionary = {}
	for entry: Dictionary in history.entries:
		var t := String(entry.get("job_type", "unknown"))
		counts[t] = int(counts.get(t, 0)) + 1
	return _top_key(counts)


func _top_key(counts: Dictionary) -> String:
	var best_key := "-"
	var best_count := 0
	for key: Variant in counts.keys():
		var count := int(counts[key])
		if count > best_count:
			best_key = String(key)
			best_count = count
	return best_key


func _dominant_job_type(detail: RefCounted) -> String:
	var job_type := String(detail.last_livelihood_result_code)
	if job_type.is_empty():
		return "unknown"
	return job_type


func _midpoint_tick(history: RefCounted) -> int:
	if history.entries.is_empty():
		return 0
	var min_tick := 2147483647
	var max_tick := 0
	for entry: Dictionary in history.entries:
		var t := int(entry.get("sim_tick", 0))
		min_tick = mini(min_tick, t)
		max_tick = maxi(max_tick, t)
	return min_tick + (max_tick - min_tick) / 2
