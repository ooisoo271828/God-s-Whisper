class_name SimulationHealthAuditService
extends RefCounted

const MINUTES_PER_STANDARD_MONTH: int = 30 * 1440
const LONG_RUNNING_JOB_WARNING_MONTHS: int = 12
const LONG_RUNNING_JOB_FAILURE_MONTHS: int = 24
const DOMINANT_ACTION_WARNING_RATIO: float = 0.70
const FEED_GENERAL_WARNING_RATIO: float = 0.70
const FEED_REPETITION_WARNING_RATIO: float = 0.60


func build_report(session: RefCounted, months: int = 24) -> Dictionary:
	var requested_months := clampi(months, 1, 120)
	var flow: Dictionary = session.get_flow_control_state()
	var observed_months := mini(requested_months, int(flow.get("month_index", 0)))
	var overview: RefCounted = session.get_world_overview()
	var report := {
		"schema_version": "simulation-health-v1",
		"requested_months": requested_months,
		"observed_months": observed_months,
		"world_seed": overview.world_seed,
		"absolute_sim_tick": overview.absolute_sim_tick,
		"state_hash": overview.state_hash,
		"status": "pass",
		"metrics": {},
		"character_findings": [] as Array[Dictionary],
		"organization_findings": [] as Array[Dictionary],
		"warnings": [] as Array[String],
		"failures": [] as Array[String],
	}
	if observed_months <= 0:
		(report["warnings"] as Array[String]).append("尚未完成任何月份，无法评估模拟活性。")
		_finalize_status(report)
		return report
	_audit_characters(session, observed_months, overview.absolute_sim_tick, report)
	_audit_world_feed(session, observed_months, report)
	_audit_organizations(session, overview.absolute_sim_tick, report)
	_audit_m4_metrics(session, report)
	_audit_m5_metrics(session, report)
	_finalize_status(report)
	return report


func format_markdown(report: Dictionary) -> String:
	var metrics: Dictionary = report.get("metrics", {})
	var lines: Array[String] = [
		"# 模拟健康审计",
		"",
		"> 状态：%s；种子：%s；观察窗口：%s/%s 个月" % [
			String(report.get("status", "unknown")).to_upper(), report.get("world_seed", 0),
			report.get("observed_months", 0), report.get("requested_months", 0),
		],
		"",
		"## 核心指标",
		"",
		"- 人物：%d；行为单一人物：%d；行为高度集中人物：%d；长时间运行 Job：%d" % [
			int(metrics.get("character_count", 0)), int(metrics.get("single_action_character_count", 0)),
			int(metrics.get("dominant_action_character_count", 0)), int(metrics.get("long_running_job_count", 0)),
		],
		"- 世界要闻：%d 条；一般行为占比 %.1f%%；重复指纹占比 %.1f%%；重要变化 %d 条" % [
			int(metrics.get("feed_entry_count", 0)), 100.0 * float(metrics.get("feed_general_ratio", 0.0)),
			100.0 * float(metrics.get("feed_repetition_ratio", 0.0)), int(metrics.get("meaningful_feed_entry_count", 0)),
		],
		"- 宗门：%d；未支持领域审查：%d；任务：%d；开放任务：%d；超长任务：%d" % [
			int(metrics.get("organization_count", 0)), int(metrics.get("unsupported_domain_review_count", 0)),
			int(metrics.get("organization_task_count", 0)), int(metrics.get("open_organization_task_count", 0)),
			int(metrics.get("long_organization_task_count", 0)),
		],
		"- 人口：%d；负资源人物：%d；超长突破：%d；SimTick %d" % [
			int(metrics.get("population_count", 0)), int(metrics.get("resource_negative_count", 0)),
			int(metrics.get("long_breakthrough_count", 0)), int(metrics.get("total_sim_tick", 0)),
		],
		"- 传播场：%d 个，%d 条传闻；人物见闻 %d 条；知识条目 %d；活动战斗 %d" % [
			int(metrics.get("rumor_field_count", 0)), int(metrics.get("total_rumors_in_fields", 0)),
			int(metrics.get("total_rumors_heard_by_characters", 0)), int(metrics.get("total_knowledge_entries", 0)),
			int(metrics.get("active_combat_count", 0)),
		],
	]
	_append_markdown_findings(lines, "失败", report.get("failures", []))
	_append_markdown_findings(lines, "警告", report.get("warnings", []))
	return "\n".join(lines) + "\n"


func _audit_characters(session: RefCounted, months: int, current_tick: int, report: Dictionary) -> void:
	var character_count := 0
	var single_action_count := 0
	var dominant_action_count := 0
	var long_running_count := 0
	for summary: RefCounted in session.get_character_summaries():
		character_count += 1
		var history: RefCounted = session.get_character_activity_history(summary.runtime_id, months)
		var type_counts: Dictionary = {}
		var running_job_months := 0
		var running_job_type := ""
		for entry: Dictionary in history.entries:
			var job_type := String(entry.get("job_type", "unknown"))
			type_counts[job_type] = int(type_counts.get(job_type, 0)) + 1
			if StringName(entry.get("status", "")) == &"running":
				var age_months := maxi(0, (current_tick - int(entry.get("sim_tick", current_tick))) / MINUTES_PER_STANDARD_MONTH)
				if age_months > running_job_months:
					running_job_months = age_months
					running_job_type = job_type
		var total_actions: int = history.entries.size()
		var dominant := _dominant_count(type_counts)
		var dominant_ratio := 0.0 if total_actions == 0 else float(dominant["count"]) / float(total_actions)
		var finding := {
			"character_runtime_id": summary.runtime_id,
			"display_name": summary.display_name,
			"action_count": total_actions,
			"unique_action_type_count": type_counts.size(),
			"dominant_action_type": dominant["key"],
			"dominant_action_ratio": dominant_ratio,
			"running_job_type": running_job_type,
			"running_job_months": running_job_months,
		}
		(report["character_findings"] as Array[Dictionary]).append(finding)
		if total_actions >= 3 and type_counts.size() <= 1:
			single_action_count += 1
		if total_actions >= 4 and dominant_ratio > DOMINANT_ACTION_WARNING_RATIO:
			dominant_action_count += 1
		if running_job_months >= LONG_RUNNING_JOB_WARNING_MONTHS:
			long_running_count += 1
			var message := "%s 的 %s Job 已连续运行约 %d 个标准月。" % [summary.display_name, running_job_type, running_job_months]
			if running_job_months >= LONG_RUNNING_JOB_FAILURE_MONTHS:
				(report["failures"] as Array[String]).append(message)
			else:
				(report["warnings"] as Array[String]).append(message)
	var metrics: Dictionary = report["metrics"]
	metrics["character_count"] = character_count
	metrics["single_action_character_count"] = single_action_count
	metrics["dominant_action_character_count"] = dominant_action_count
	metrics["long_running_job_count"] = long_running_count
	if character_count > 0 and float(single_action_count) / float(character_count) > 0.50:
		(report["failures"] as Array[String]).append("超过半数人物在观察窗口内只有一种行为类型。")
	elif dominant_action_count > 0:
		(report["warnings"] as Array[String]).append("%d 名人物的单一行为占比超过 %.0f%%。" % [dominant_action_count, 100.0 * DOMINANT_ACTION_WARNING_RATIO])


func _audit_world_feed(session: RefCounted, months: int, report: Dictionary) -> void:
	var feed: RefCounted = session.get_world_event_feed(months)
	var type_counts: Dictionary = {}
	var fingerprints: Dictionary = {}
	var general_count := 0
	var meaningful_count := 0
	for entry: Dictionary in feed.entries:
		var job_type := String(entry.get("job_type", "unknown"))
		type_counts[job_type] = int(type_counts.get(job_type, 0)) + 1
		var fingerprint := "%s|%s|%s" % [entry.get("actor_runtime_id", 0), job_type, entry.get("title", "")]
		fingerprints[fingerprint] = true
		if StringName(entry.get("importance", "general")) == &"general":
			general_count += 1
		else:
			meaningful_count += 1
	var total: int = feed.entries.size()
	var general_ratio := 0.0 if total == 0 else float(general_count) / float(total)
	var repetition_ratio := 0.0 if total == 0 else 1.0 - float(fingerprints.size()) / float(total)
	var dominant := _dominant_count(type_counts)
	var metrics: Dictionary = report["metrics"]
	metrics["feed_entry_count"] = total
	metrics["feed_general_ratio"] = general_ratio
	metrics["feed_repetition_ratio"] = repetition_ratio
	metrics["meaningful_feed_entry_count"] = meaningful_count
	metrics["dominant_feed_type"] = dominant["key"]
	metrics["dominant_feed_type_count"] = dominant["count"]
	if total > 0 and general_ratio > FEED_GENERAL_WARNING_RATIO:
		(report["warnings"] as Array[String]).append("世界要闻中一般行为占比 %.1f%%，重要变化被日常记录淹没。" % (100.0 * general_ratio))
	if total > 0 and repetition_ratio > FEED_REPETITION_WARNING_RATIO:
		(report["warnings"] as Array[String]).append("世界要闻重复指纹占比 %.1f%%。" % (100.0 * repetition_ratio))
	if months >= 24 and meaningful_count == 0:
		(report["failures"] as Array[String]).append("最近 %d 个月世界要闻中没有任何重要变化。" % months)


func _audit_organizations(session: RefCounted, current_tick: int, report: Dictionary) -> void:
	var organization_count := 0
	var unsupported_review_count := 0
	var task_count := 0
	var open_task_count := 0
	var long_task_count := 0
	for summary: RefCounted in session.get_organization_summaries():
		organization_count += 1
		var detail: RefCounted = session.get_organization_detail(summary.runtime_id)
		var unsupported_domains: Array[String] = []
		for review: Dictionary in detail.affair_domain_reviews:
			if (review.get("rejection_reasons", []) as Array).has("no_supported_trigger"):
				unsupported_review_count += 1
				unsupported_domains.append(String(review.get("display_name", review.get("domain_id", ""))))
		var long_tasks: Array[Dictionary] = []
		for task: Dictionary in detail.tasks:
			task_count += 1
			var is_open := StringName(task.get("status", "")) in [&"draft", &"published", &"delivered", &"responding", &"in_progress"]
			if is_open:
				open_task_count += 1
			var end_tick := current_tick if is_open else int(task.get("closed_sim_tick", current_tick))
			var age_months := maxi(0, (end_tick - int(task.get("created_sim_tick", end_tick))) / MINUTES_PER_STANDARD_MONTH)
			if age_months >= LONG_RUNNING_JOB_FAILURE_MONTHS:
				long_task_count += 1
				var execution_job_summaries: Array[Dictionary] = []
				for job: Dictionary in task.get("execution_jobs", []):
					execution_job_summaries.append({
						"runtime_id": job.get("runtime_id", 0),
						"job_type": job.get("job_type", ""),
						"status": job.get("status", ""),
						"created_month": int(job.get("created_sim_tick", 0)) / MINUTES_PER_STANDARD_MONTH,
						"finished_month": int(job.get("last_update_sim_tick", 0)) / MINUTES_PER_STANDARD_MONTH,
						"workload_months": float(job.get("workload", 0)) / float(MINUTES_PER_STANDARD_MONTH),
					})
				long_tasks.append({
					"runtime_id": task.get("runtime_id", 0),
					"status": task.get("status", ""),
					"age_months": age_months,
					"execution_jobs": execution_job_summaries,
				})
		(report["organization_findings"] as Array[Dictionary]).append({
			"organization_runtime_id": summary.runtime_id,
			"display_name": summary.display_name,
			"unsupported_domains": unsupported_domains,
			"issue_count": detail.issues.size(),
			"task_count": detail.tasks.size(),
			"active_task_count": detail.active_tasks.size(),
			"long_tasks": long_tasks,
		})
	var metrics: Dictionary = report["metrics"]
	metrics["organization_count"] = organization_count
	metrics["unsupported_domain_review_count"] = unsupported_review_count
	metrics["organization_task_count"] = task_count
	metrics["open_organization_task_count"] = open_task_count
	metrics["long_organization_task_count"] = long_task_count
	if unsupported_review_count > 0:
		(report["warnings"] as Array[String]).append("宗门审查中有 %d 个领域入口尚无支持触发器。" % unsupported_review_count)
	if long_task_count > 0:
		(report["failures"] as Array[String]).append("有 %d 个宗门任务耗时达到或超过 %d 个标准月。" % [long_task_count, LONG_RUNNING_JOB_FAILURE_MONTHS])


func _audit_m4_metrics(session: RefCounted, report: Dictionary) -> void:
	var metrics: Dictionary = report["metrics"]
	var summaries: Array[RefCounted] = session.get_character_summaries()
	var pop := summaries.size()
	metrics["population_count"] = pop
	if pop < 32:
		(report["warnings"] as Array[String]).append("总人口 %d，低于 32 的低人口警戒线。" % pop)
	elif pop > 48:
		(report["warnings"] as Array[String]).append("总人口 %d，超过 48 的高人口警戒线。" % pop)
	var resource_negatives: Array[String] = []
	for summary: RefCounted in summaries:
		var detail: RefCounted = session.get_character_detail(summary.runtime_id)
		if detail == null:
			continue
		if detail.immortal_rice_units < 0:
			resource_negatives.append("%s: 仙稻%d" % [summary.display_name, detail.immortal_rice_units])
		if detail.immortal_qi_units < 0:
			resource_negatives.append("%s: 仙炁%d" % [summary.display_name, detail.immortal_qi_units])
		if detail.cultivation_progress_to_next_realm < 0:
			resource_negatives.append("%s: 修为%d" % [summary.display_name, detail.cultivation_progress_to_next_realm])
	metrics["resource_negative_count"] = resource_negatives.size()
	if not resource_negatives.is_empty():
		(report["failures"] as Array[String]).append("人物资源为负：%s" % "；".join(resource_negatives))
	var breakthrough_long_count := 0
	for summary: RefCounted in summaries:
		var detail: RefCounted = session.get_character_detail(summary.runtime_id)
		if detail == null:
			continue
		if detail.breakthrough_attempt_count > 0 and detail.last_breakthrough_result_code == &"in_progress":
			var running_ticks: int = session.get_world_overview().absolute_sim_tick - (detail.died_sim_tick if detail.died_sim_tick > 0 else 0)
			if running_ticks > MINUTES_PER_STANDARD_MONTH * 12:
				breakthrough_long_count += 1
	metrics["long_breakthrough_count"] = breakthrough_long_count
	if breakthrough_long_count > 0:
		(report["warnings"] as Array[String]).append("%d 个人物的突破尝试已持续超过 12 个标准月。" % breakthrough_long_count)
	var org_summaries: Array[RefCounted] = session.get_organization_summaries()
	var total_items := 0
	for org_summary: RefCounted in org_summaries:
		var org_detail: RefCounted = session.get_organization_detail(org_summary.runtime_id)
		if org_detail == null:
			continue
		var rice := int(org_detail.resources.get("immortal_rice_units", 0))
		var qi := int(org_detail.resources.get("immortal_qi_units", 0))
		if rice < 0 or qi < 0:
			(report["failures"] as Array[String]).append("宗门%d %s 资源为负。" % [org_summary.runtime_id, org_summary.display_name])
		total_items += int(metrics.get("organization_item_count", 0))
	var world_overview: RefCounted = session.get_world_overview()
	metrics["total_sim_tick"] = world_overview.absolute_sim_tick


func _audit_m5_metrics(session: RefCounted, report: Dictionary) -> void:
	var metrics: Dictionary = report["metrics"]
	var rumor_field_count := 0
	var total_rumors := 0
	var total_knowledge_entries := 0
	var total_rumors_heard := 0
	var world: Variant = _access_world(session)
	if world != null:
		if world.rumor_fields != null:
			for field: Variant in world.rumor_fields.get_all_fields():
				rumor_field_count += 1
				total_rumors += field.get_recent_rumors(64).size()
		for character_runtime_id: int in world.characters.get_runtime_ids():
			var character: Variant = world.characters.get_character(character_runtime_id)
			if character == null:
				continue
			if character.knowledge_state != null:
				total_knowledge_entries += character.knowledge_state.get_entry_count()
			if character.decision_state != null and character.decision_state.cognition != null:
				total_rumors_heard += character.decision_state.cognition.recent_rumors.size()
	metrics["rumor_field_count"] = rumor_field_count
	metrics["total_rumors_in_fields"] = total_rumors
	metrics["total_knowledge_entries"] = total_knowledge_entries
	metrics["total_rumors_heard_by_characters"] = total_rumors_heard
	var combat_count := 0
	if world != null and world.combat_service != null:
		combat_count = world.combat_service.get_active_combat_count()
	metrics["active_combat_count"] = combat_count


func _access_world(session: RefCounted) -> Variant:
	if session == null or not session.has_method("get_world_state_reference"):
		return null
	return session.get_world_state_reference()


func _dominant_count(counts: Dictionary) -> Dictionary:
	var best_key := ""
	var best_count := 0
	var keys: Array = counts.keys()
	keys.sort()
	for raw_key: Variant in keys:
		var key := String(raw_key)
		var count := int(counts[raw_key])
		if count > best_count:
			best_key = key
			best_count = count
	return {"key": best_key, "count": best_count}


func _finalize_status(report: Dictionary) -> void:
	if not (report["failures"] as Array).is_empty():
		report["status"] = "fail"
	elif not (report["warnings"] as Array).is_empty():
		report["status"] = "warn"
	else:
		report["status"] = "pass"


func _append_markdown_findings(lines: Array[String], title: String, findings: Array) -> void:
	if findings.is_empty():
		return
	lines.append("")
	lines.append("## %s" % title)
	lines.append("")
	for raw_finding: Variant in findings:
		lines.append("- %s" % String(raw_finding))
