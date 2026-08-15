class_name SimulationHealthAuditService
extends RefCounted

const DETERMINISTIC_SORT := preload("res://src/sim/ordering/deterministic_sort.gd")

const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")

const MINUTES_PER_STANDARD_MONTH: int = 30 * 1440
const LONG_RUNNING_JOB_WARNING_MONTHS: int = 12
const LONG_RUNNING_JOB_FAILURE_MONTHS: int = 24
const DOMINANT_ACTION_WARNING_RATIO: float = 0.70
const FEED_GENERAL_WARNING_RATIO: float = 0.70
const FEED_REPETITION_WARNING_RATIO: float = 0.60

# 6B.8 空间健康度量：行为时间三大支柱（1:1:1 设计思想），移动为子过程单列。
const PILLAR_CULTIVATION_JOB_TYPES: Array[StringName] = [
	&"cultivate", &"recover", &"substage_breakthrough", &"realm_breakthrough",
]
const PILLAR_ACQUISITION_JOB_TYPES: Array[StringName] = [
	&"gather_resource", &"wilderness_challenge", &"study_technique", &"write_technique",
	&"organization_task_pickup", &"organization_task_deliver", &"routine",
]
const PILLAR_SOCIAL_JOB_TYPES: Array[StringName] = [
	&"socialize", &"information", &"organization_management",
]
const MOVEMENT_TIME_WARNING_RATIO: float = 0.35
const MOVEMENT_TIME_FAILURE_RATIO: float = 0.70
const IN_TRANSIT_WARNING_RATIO: float = 0.50
const PILLAR_BALANCE_WARNING_RATIO: float = 0.60
const LOCATION_UTILIZATION_WARNING_RATIO: float = 0.20  # 已弃用判定：全量地点分母口径，仅保留指标不再触发告警
const PATH_CACHE_HIT_WARNING_RATIO: float = 0.30
const PATH_CACHE_QUERY_SAMPLE_FLOOR: int = 500

# 锚点 E（人烟密度）口径修正 2A：travel_anchor 只是导航锚点，没有内容、没有停留理由。
# 把它计入分母会把"世界有多空"稀释成假象（115 分母里 68 个是锚点）。
# 真实分母 = 内容目的地（资源点/挑战点/宗门驻地/遗迹）。
const NON_DESTINATION_LOCATION_TYPES: Array[StringName] = [&"travel_anchor"]
const DESTINATION_UTILIZATION_WARNING_RATIO: float = 0.35
# 口径修正 2B：快照利用率的天花板是"人口/地点数"，单看瞬时会把正常世界误判为鬼城。
# 时间积分覆盖率回答的是另一个问题：这张图长期到底有没有被用过。
const DESTINATION_COVERAGE_WARNING_RATIO: float = 0.80

# 锚点 E 时间积分累加器：纯诊断，不进入权威状态、不参与状态哈希、不触碰随机流。
var _coverage_ever_occupied: Dictionary = {}
var _coverage_sample_count: int = 0

# 6B.9 宗门兴亡弧光审计（#94）：从宗门生命周期字段重构“覆灭/兴→衰/兴/衰/稳”弧分布。
# 反塌空下限：活跃宗门数不得低于此值（与 OrganizationLifecycleService.MIN_ACTIVE_ORGANIZATIONS 对齐）。
const LIFECYCLE_MIN_ACTIVE_ORGANIZATIONS: int = 3
# 弧判定阈值：峰值领地对当前领地的倍数，用于识别“曾壮大”。
const ARC_RISE_RATIO: float = 1.10
const ARC_FALL_RATIO: float = 0.75
# 仅当峰值领地达到该规模，才将“峰值>当前”视为一次有意义壮大（避免小宗门退化被误判为兴→衰）。
const ARC_RISE_MIN_PEAK_TERRITORY: int = 3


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
	_audit_organization_lifecycle(session, report)
	_audit_wage_metrics(session, observed_months, overview.absolute_sim_tick, report)
	_audit_expansion_metrics(session, observed_months, overview.absolute_sim_tick, report)
	_audit_token_metrics(session, observed_months, overview.absolute_sim_tick, report)
	_audit_info_metrics(session, observed_months, overview.absolute_sim_tick, report)
	_audit_m4_metrics(session, report)
	_audit_m5_metrics(session, report)
	_audit_spatial_metrics(session, report)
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
		"- 兴亡弧（#94）：活跃 %d / 濒危 %d / 已覆灭 %d；弧分布 覆灭%d·兴→衰%d·兴%d·衰%d·稳%d" % [
			int(metrics.get("organization_active_count", 0)), int(metrics.get("organization_declining_count", 0)),
			int(metrics.get("organization_dissolved_count", 0)),
			int(metrics.get("organization_arc_collapsed", 0)), int(metrics.get("organization_arc_rise_then_fall", 0)),
			int(metrics.get("organization_arc_rise", 0)), int(metrics.get("organization_arc_fall", 0)),
			int(metrics.get("organization_arc_stable", 0)),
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
		"- 行为时间：修炼 %.1f%% / 资源功法装备 %.1f%% / 社交换信息 %.1f%%（移动另占总时长 %.1f%%）" % [
			100.0 * float(metrics.get("pillar_ratio_cultivation", 0.0)),
			100.0 * float(metrics.get("pillar_ratio_acquisition", 0.0)),
			100.0 * float(metrics.get("pillar_ratio_social", 0.0)),
			100.0 * float(metrics.get("movement_time_ratio", 0.0)),
		],
		"- 行为次数：修炼 %d(%.1f%%) / 资源功法装备 %d(%.1f%%) / 社交换信息 %d(%.1f%%)" % [
			int(metrics.get("behavior_count_cultivation", 0)), 100.0 * float(metrics.get("pillar_count_ratio_cultivation", 0.0)),
			int(metrics.get("behavior_count_acquisition", 0)), 100.0 * float(metrics.get("pillar_count_ratio_acquisition", 0.0)),
			int(metrics.get("behavior_count_social", 0)), 100.0 * float(metrics.get("pillar_count_ratio_social", 0.0)),
		],
		"- 空间：移动 Job %d（失败 %d）；在途 %d 人（%.1f%%）；地点利用 %d/%d；占用亚格 %d；热点地点 %d 聚 %d 人" % [
			int(metrics.get("move_job_count", 0)), int(metrics.get("move_job_failed_count", 0)),
			int(metrics.get("in_transit_character_count", 0)), 100.0 * float(metrics.get("in_transit_ratio", 0.0)),
			int(metrics.get("occupied_location_count", 0)), int(metrics.get("location_count", 0)),
			int(metrics.get("occupied_subgrid_count", 0)),
			int(metrics.get("hotspot_location_runtime_id", 0)), int(metrics.get("hotspot_character_count", 0)),
		],
		"- 人烟密度（锚点 E，目的地口径）：此刻 %d/%d（%.1f%%，占人口天花板 %.1f%%）；%s覆盖 %.1f%%；从未踏足 %d 个" % [
			int(metrics.get("occupied_destination_count", 0)), int(metrics.get("destination_location_count", 0)),
			100.0 * float(metrics.get("destination_utilization_ratio", 0.0)),
			100.0 * float(metrics.get("destination_utilization_vs_ceiling", 0.0)),
			("逐月采样 %d 次，" % int(metrics.get("location_coverage_sample_count", 0))
				if bool(metrics.get("location_coverage_sampled", false)) else "未采样（快照近似）"),
			100.0 * float(metrics.get("destination_coverage_ratio", 0.0)),
			int(metrics.get("never_visited_destination_count", 0)),
		],
		"- 宗门仙稻：池合计 %d；累计欠薪 %d（%d 个宗门）；工资发放事件 %d 条 / 欠薪事件 %d 条" % [
			int(metrics.get("organization_pool_rice_total", 0)), int(metrics.get("organization_deferred_wage_rice_total", 0)),
			int(metrics.get("wage_deferred_organization_count", 0)),
			int(metrics.get("wage_paid_event_count", 0)), int(metrics.get("wage_deferred_event_count", 0)),
		],
		"- 建设财年（一次性支出）：扩地 %d 次，建设费合计 %d 仙稻" % [
			int(metrics.get("territory_expansion_event_count", 0)), int(metrics.get("territory_expansion_rice_total", 0)),
		],
		"- 点券经济：发行 %d / 回笼 %d / 流通 %d；活动商店条目 %d（对账：发行=回笼+流通）" % [
			int(metrics.get("token_issued_total", 0)), int(metrics.get("token_redeemed_total", 0)),
			int(metrics.get("token_circulating_total", 0)), int(metrics.get("shop_active_listing_count", 0)),
		],
		"- 信息分层：感知点 %d；人物 InfoItem %d；知识条目 %d（进度和 %d）；调查行为 %d 次" % [
			int(metrics.get("perceptible_trace_count", 0)), int(metrics.get("info_item_total", 0)),
			int(metrics.get("knowledge_entry_total", 0)), int(metrics.get("knowledge_progress_sum", 0)),
			int(metrics.get("investigate_behavior_count", 0)),
		],
		"- 路径缓存：查询 %d 次，命中率 %.1f%%，驻留 %d 条；Job 记录累计 %d 条" % [
			int(metrics.get("path_query_count", 0)), 100.0 * float(metrics.get("path_cache_hit_ratio", 0.0)),
			int(metrics.get("path_cache_size", 0)), int(metrics.get("spatial_job_record_count", 0)),
		],
	]
	var move_failure_reasons: Dictionary = metrics.get("move_failure_reasons", {})
	if not move_failure_reasons.is_empty():
		var reason_keys: Array = move_failure_reasons.keys()
		DETERMINISTIC_SORT.mixed_string_keys_in_place(reason_keys)
		var reason_parts: Array[String] = []
		for raw_reason: Variant in reason_keys:
			reason_parts.append("%s×%d" % [String(raw_reason), int(move_failure_reasons[raw_reason])])
		lines.append("- 移动失败原因分布：%s" % "；".join(reason_parts))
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


## 6B.9 宗门兴亡弧光审计（#94）：从宗门生命周期字段重构兴亡弧分布。
## 只读：依赖 organization_state 的 lifecycle_status / peak_* / is_dissolved() 字段，不触碰随机流或权威写入。
func _audit_organization_lifecycle(session: RefCounted, report: Dictionary) -> void:
	var metrics: Dictionary = report["metrics"]
	var world: Variant = _access_world(session)
	if world == null:
		return
	var arc_counts: Dictionary = {"collapsed": 0, "rise_then_fall": 0, "rise": 0, "fall": 0, "stable": 0}
	var active_count := 0
	var declining_count := 0
	var dissolved_count := 0
	for organization_runtime_id: int in world.organizations.get_runtime_ids():
		var organization: Variant = world.organizations.get_organization(organization_runtime_id)
		if organization == null:
			continue
		if organization.is_dissolved():
			dissolved_count += 1
			arc_counts["collapsed"] += 1
			continue
		if organization.lifecycle_status == &"declining":
			declining_count += 1
		elif organization.lifecycle_status == &"active":
			active_count += 1
		var current_terr: int = organization.territory_cell_runtime_ids.size()
		var peak_terr: int = int(organization.peak_territory_cell_count)
		var rose: bool = peak_terr > current_terr * ARC_RISE_RATIO and peak_terr >= ARC_RISE_MIN_PEAK_TERRITORY
		var fell: bool = current_terr < maxi(1, peak_terr) * ARC_FALL_RATIO
		if rose and fell:
			arc_counts["rise_then_fall"] += 1
		elif rose:
			arc_counts["rise"] += 1
		elif fell:
			arc_counts["fall"] += 1
		else:
			arc_counts["stable"] += 1
	metrics["organization_active_count"] = active_count
	metrics["organization_declining_count"] = declining_count
	metrics["organization_dissolved_count"] = dissolved_count
	metrics["organization_arc_collapsed"] = arc_counts["collapsed"]
	metrics["organization_arc_rise_then_fall"] = arc_counts["rise_then_fall"]
	metrics["organization_arc_rise"] = arc_counts["rise"]
	metrics["organization_arc_fall"] = arc_counts["fall"]
	metrics["organization_arc_stable"] = arc_counts["stable"]
	# 反塌空健康信号：活跃宗门跌破下限，意味着兴亡弧线失去“rise”源头。
	if active_count < LIFECYCLE_MIN_ACTIVE_ORGANIZATIONS:
		(report["failures"] as Array[String]).append("活跃宗门仅 %d 个，低于 %d 的下限，兴亡弧线可能因塌空失去复兴源头。" % [active_count, LIFECYCLE_MIN_ACTIVE_ORGANIZATIONS])


## 批次3 / 3B：宗门仙稻池与工资结算健康度量（只读，不触碰随机流/权威写入）。
func _audit_wage_metrics(session: RefCounted, months: int, current_tick: int, report: Dictionary) -> void:
	var metrics: Dictionary = report["metrics"]
	var world: Variant = _access_world(session)
	if world == null:
		return
	var pool_total: int = 0
	var deferred_total: int = 0
	var org_with_deferred := 0
	for organization_runtime_id: int in world.organizations.get_runtime_ids():
		var organization: Variant = world.organizations.get_organization(organization_runtime_id)
		if organization == null:
			continue
		var pool: int = int(organization.resources.get("immortal_rice_units", 0))
		var deferred: int = int(organization.resources.get("deferred_wage_rice", 0))
		pool_total += pool
		if deferred > 0:
			deferred_total += deferred
			org_with_deferred += 1
		if pool < 0 or deferred < 0:
			(report["failures"] as Array[String]).append("宗门%d %s 工资/仙稻资源为负（池=%d 欠薪=%d）。" % [
				organization_runtime_id, organization.display_name, pool, deferred])
	var wage_paid := 0
	var wage_deferred := 0
	if world.event_store != null:
		var window_start: int = current_tick - months * MINUTES_PER_STANDARD_MONTH
		for event: Dictionary in world.event_store.to_canonical_array():
			if int(event.get("world_tick", 0)) < window_start:
				continue
			var event_type := String(event.get("event_type", ""))
			if event_type == "organization_wage_paid":
				wage_paid += 1
			elif event_type == "organization_wage_deferred":
				wage_deferred += 1
	metrics["organization_pool_rice_total"] = pool_total
	metrics["organization_deferred_wage_rice_total"] = deferred_total
	metrics["wage_deferred_organization_count"] = org_with_deferred
	metrics["wage_paid_event_count"] = wage_paid
	metrics["wage_deferred_event_count"] = wage_deferred
	if org_with_deferred > 0:
		(report["warnings"] as Array[String]).append("%d 个宗门存在欠薪（累计 %d 仙稻），季度结算时宗门池一度不足。" % [org_with_deferred, deferred_total])


# 批次3 / 3D：建设财年审计——扩地建设支出（一次性、投资性）与稳态年度经济（工资/任务报酬）分开统计。
func _audit_expansion_metrics(session: RefCounted, months: int, current_tick: int, report: Dictionary) -> void:
	var metrics: Dictionary = report["metrics"]
	var world: Variant = _access_world(session)
	if world == null or world.event_store == null:
		return
	var expansion_events := 0
	var expansion_rice_total := 0
	var window_start: int = current_tick - months * MINUTES_PER_STANDARD_MONTH
	for event: Dictionary in world.event_store.to_canonical_array():
		if int(event.get("world_tick", 0)) < window_start:
			continue
		if String(event.get("event_type", "")) != "territory_claimed":
			continue
		expansion_events += 1
		expansion_rice_total += int(event.get("structured_payload", {}).get("expansion_rice", 0))
	metrics["territory_expansion_event_count"] = expansion_events
	metrics["territory_expansion_rice_total"] = expansion_rice_total
	if expansion_events > 0 and expansion_rice_total <= 0:
		(report["warnings"] as Array[String]).append("检测到 %d 次扩地但建设费总额为 0——扩地可能未足额扣款。" % expansion_events)


# 批次4 / 4E：点券经济审计——任务发行 vs 商店回笼 vs 流通余额（对账：发行 = 回笼 + 流通）。
# 2026-08-14 S1 修复：点券守恒是全程不变式，不受"最近表现窗口"影响。
# 旧实现按窗口过滤事件（build_report 的 months 被 clampi 到 120），而 circulating 是全局快照——
# 长跑（240 月）会丢弃早期发行/回笼，造成假性账本不平（实测全量 230=160+70 守恒，窗口切后 140≠185）。
# 故此处**不做窗口过滤**，对账全量事件。
func _audit_token_metrics(session: RefCounted, months: int, current_tick: int, report: Dictionary) -> void:
	var metrics: Dictionary = report["metrics"]
	var world: Variant = _access_world(session)
	if world == null or world.event_store == null:
		return
	var issued := 0
	var redeemed := 0
	for event: Dictionary in world.event_store.to_canonical_array():
		var event_type := String(event.get("event_type", ""))
		var payload: Dictionary = event.get("structured_payload", {})
		if event_type == "organization_task_token_issued":
			issued += int(payload.get("token_amount", 0))
		elif event_type == "war_contribution_rewarded":
			# S8：战争贡献奖励也是发行源（S6 直接给参战者发 token，事件带 token_amount）。
			issued += int(payload.get("token_amount", 0))
		elif event_type == "organization_shop_purchase_completed":
			redeemed += int(payload.get("token_amount", 0))
	var circulating := 0
	for cid: Variant in world.characters.get_runtime_ids():
		var c: Variant = world.characters.get_character(int(cid))
		if c != null and c.cultivation_state != null:
			circulating += int(c.cultivation_state.token_units)
	var active_listings := 0
	for oid: Variant in world.organizations.get_runtime_ids():
		var org: Variant = world.organizations.get_organization(int(oid))
		for listing: RefCounted in org.shop_listings:
			if listing.status == &"active":
				active_listings += 1
	metrics["token_issued_total"] = issued
	metrics["token_redeemed_total"] = redeemed
	metrics["token_circulating_total"] = circulating
	metrics["shop_active_listing_count"] = active_listings
	# 对账：发行 = 回笼 + 流通（点券只由任务发行、只被商店销毁）
	if issued != redeemed + circulating:
		(report["failures"] as Array[String]).append("点券账本不平：发行 %d ≠ 回笼 %d + 流通 %d。" % [issued, redeemed, circulating])
	for cid: Variant in world.characters.get_runtime_ids():
		var c: Variant = world.characters.get_character(int(cid))
		if c != null and c.cultivation_state != null and int(c.cultivation_state.token_units) < 0:
			(report["failures"] as Array[String]).append("人物%d点券余额为负。" % int(cid))


# 批次5 / 5H：信息分层审计——事实（感知点）、人物 InfoItem、知识进度、调查行为与活性。
func _audit_info_metrics(session: RefCounted, months: int, current_tick: int, report: Dictionary) -> void:
	var metrics: Dictionary = report["metrics"]
	var world: Variant = _access_world(session)
	if world == null:
		return
	var trace_count := 0
	if world.traces != null:
		trace_count = world.traces.get_runtime_ids().size()
	var info_item_total := 0
	var knowledge_entry_total := 0
	var knowledge_progress_sum := 0
	var info_unconsumed_high := 0
	var window_start: int = current_tick - months * MINUTES_PER_STANDARD_MONTH
	for cid: Variant in world.characters.get_runtime_ids():
		var c: Variant = world.characters.get_character(int(cid))
		if c == null or c.decision_state == null or c.decision_state.cognition == null:
			continue
		var cognition: Variant = c.decision_state.cognition
		info_item_total += cognition.info_items.size()
		for item: RefCounted in cognition.info_items:
			# 活性警告：高价值 InfoItem 存在超过 2 年且从未被决策消费
			if String(item.value_tier) in ["high", "extreme"] and not bool(item.read_by_decision) and int(item.acquired_sim_tick) < current_tick - 2 * 12 * MINUTES_PER_STANDARD_MONTH:
				info_unconsumed_high += 1
		if c.knowledge_state != null:
			knowledge_entry_total += c.knowledge_state.get_entry_count()
			for entry: Dictionary in c.knowledge_state.to_canonical_dict().get("entries", []):
				knowledge_progress_sum += int(entry.get("progress", 0))
	var investigate_count := 0
	if world.event_store != null:
		for event: Dictionary in world.event_store.to_canonical_array():
			if int(event.get("world_tick", 0)) < window_start:
				continue
			if String(event.get("event_type", "")) == "trace_investigated":
				investigate_count += 1
	metrics["perceptible_trace_count"] = trace_count
	metrics["info_item_total"] = info_item_total
	metrics["knowledge_entry_total"] = knowledge_entry_total
	metrics["knowledge_progress_sum"] = knowledge_progress_sum
	metrics["investigate_behavior_count"] = investigate_count
	metrics["info_unconsumed_high_count"] = info_unconsumed_high
	if info_unconsumed_high > 0:
		(report["warnings"] as Array[String]).append("%d 条高价值信息长期存在但未被任何决策消费（信息活性警告）。" % info_unconsumed_high)


func _audit_m4_metrics(session: RefCounted, report: Dictionary) -> void:
	var metrics: Dictionary = report["metrics"]
	var summaries: Array[RefCounted] = session.get_character_summaries()
	var pop: int = session.get_alive_character_count()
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
				total_rumors_heard += character.decision_state.cognition.info_items.size()
	metrics["rumor_field_count"] = rumor_field_count
	metrics["total_rumors_in_fields"] = total_rumors
	metrics["total_knowledge_entries"] = total_knowledge_entries
	metrics["total_rumors_heard_by_characters"] = total_rumors_heard
	var combat_count := 0
	if world != null and world.combat_service != null:
		combat_count = world.combat_service.get_active_combat_count()
	metrics["active_combat_count"] = combat_count


## 锚点 E 时间积分采样（2B）：长跑过程中每月调用一次，累积"曾被踏足过"的地点并集。
## 只读快照；未接采样器时 build_report 自动退化为快照口径，不会报出误导性的 0 覆盖。
func observe_spatial_coverage(session: RefCounted) -> void:
	var world: Variant = _access_world(session)
	if world == null:
		return
	_coverage_sample_count += 1
	for character_runtime_id: int in world.characters.get_runtime_ids():
		var character: Variant = world.characters.get_character(character_runtime_id)
		if character == null or character.life_state != &"alive":
			continue
		var location_runtime_id: int = int(character.location_runtime_id)
		if location_runtime_id > 0:
			_coverage_ever_occupied[location_runtime_id] = int(_coverage_ever_occupied.get(location_runtime_id, 0)) + 1


func reset_spatial_coverage() -> void:
	_coverage_ever_occupied.clear()
	_coverage_sample_count = 0


## 6B.8 空间健康度量：移动时间预算、在途比例、失败原因分布、路径缓存、地点利用率与热点。
## 只读：不得触碰随机流、不得写入权威状态、不得调用会改写路径缓存的查询。
func _audit_spatial_metrics(session: RefCounted, report: Dictionary) -> void:
	var metrics: Dictionary = report["metrics"]
	var world: Variant = _access_world(session)
	if world == null:
		return
	var cultivation_minutes: int = 0
	var acquisition_minutes: int = 0
	var social_minutes: int = 0
	var other_minutes: int = 0
	var movement_minutes: int = 0
	var cultivation_count: int = 0
	var acquisition_count: int = 0
	var social_count: int = 0
	var other_count: int = 0
	var move_job_total: int = 0
	var move_job_failed: int = 0
	var alive_count: int = 0
	var in_transit_count: int = 0
	var job_record_total: int = 0
	var move_failure_reasons: Dictionary = {}
	var occupancy: Dictionary = {}
	var occupied_subgrids: Dictionary = {}
	for character_runtime_id: int in world.characters.get_runtime_ids():
		var character: Variant = world.characters.get_character(character_runtime_id)
		if character == null or character.life_state != &"alive":
			continue
		alive_count += 1
		var location_key: String = str(character.location_runtime_id)
		occupancy[location_key] = int(occupancy.get(location_key, 0)) + 1
		occupied_subgrids[SGS.subgrid_key(character.subgrid_x, character.subgrid_y)] = true
		if character.decision_state == null:
			continue
		var foreground_job_runtime_id: int = character.decision_state.foreground_job_runtime_id
		for raw_job: Variant in character.decision_state.jobs:
			var job_type: StringName = raw_job.job_type
			var status: StringName = raw_job.status
			var spent: int = maxi(0, mini(int(raw_job.progress), int(raw_job.workload)))
			job_record_total += 1
			if job_type == &"move":
				movement_minutes += spent
				move_job_total += 1
				if status == &"failed":
					move_job_failed += 1
					var reason: String = String(raw_job.result_code)
					if reason.is_empty():
						reason = "unspecified"
					move_failure_reasons[reason] = int(move_failure_reasons.get(reason, 0)) + 1
				if status == &"running" and int(raw_job.runtime_id) == foreground_job_runtime_id:
					in_transit_count += 1
			elif PILLAR_CULTIVATION_JOB_TYPES.has(job_type):
				cultivation_minutes += spent
				cultivation_count += 1
			elif PILLAR_ACQUISITION_JOB_TYPES.has(job_type):
				acquisition_minutes += spent
				acquisition_count += 1
			elif PILLAR_SOCIAL_JOB_TYPES.has(job_type):
				social_minutes += spent
				social_count += 1
			else:
				other_minutes += spent
				other_count += 1
	var pillar_total: int = cultivation_minutes + acquisition_minutes + social_minutes + other_minutes
	var grand_total: int = pillar_total + movement_minutes
	metrics["spatial_alive_character_count"] = alive_count
	metrics["spatial_job_record_count"] = job_record_total
	metrics["behavior_minutes_cultivation"] = cultivation_minutes
	metrics["behavior_minutes_acquisition"] = acquisition_minutes
	metrics["behavior_minutes_social"] = social_minutes
	metrics["behavior_minutes_other"] = other_minutes
	metrics["behavior_minutes_movement"] = movement_minutes
	metrics["behavior_minutes_total"] = grand_total
	var movement_ratio: float = 0.0 if grand_total <= 0 else float(movement_minutes) / float(grand_total)
	metrics["movement_time_ratio"] = movement_ratio
	metrics["pillar_ratio_cultivation"] = 0.0 if pillar_total <= 0 else float(cultivation_minutes) / float(pillar_total)
	metrics["pillar_ratio_acquisition"] = 0.0 if pillar_total <= 0 else float(acquisition_minutes) / float(pillar_total)
	metrics["pillar_ratio_social"] = 0.0 if pillar_total <= 0 else float(social_minutes) / float(pillar_total)
	# 次数口径：与分钟口径并列，用于区分"修炼单次太长"与"根本不发生该类行为"。
	var pillar_count_total: int = cultivation_count + acquisition_count + social_count + other_count
	metrics["behavior_count_cultivation"] = cultivation_count
	metrics["behavior_count_acquisition"] = acquisition_count
	metrics["behavior_count_social"] = social_count
	metrics["behavior_count_other"] = other_count
	metrics["pillar_count_ratio_cultivation"] = 0.0 if pillar_count_total <= 0 else float(cultivation_count) / float(pillar_count_total)
	metrics["pillar_count_ratio_acquisition"] = 0.0 if pillar_count_total <= 0 else float(acquisition_count) / float(pillar_count_total)
	metrics["pillar_count_ratio_social"] = 0.0 if pillar_count_total <= 0 else float(social_count) / float(pillar_count_total)
	var in_transit_ratio: float = 0.0 if alive_count <= 0 else float(in_transit_count) / float(alive_count)
	metrics["in_transit_character_count"] = in_transit_count
	metrics["in_transit_ratio"] = in_transit_ratio
	metrics["move_job_count"] = move_job_total
	metrics["move_job_failed_count"] = move_job_failed
	metrics["move_failure_reasons"] = move_failure_reasons
	var location_total: int = world.map_state.get_location_count()
	var occupied_locations: int = occupancy.size()
	var hotspot: Dictionary = _dominant_count(occupancy)
	metrics["location_count"] = location_total
	metrics["occupied_location_count"] = occupied_locations
	metrics["location_utilization_ratio"] = 0.0 if location_total <= 0 else float(occupied_locations) / float(location_total)
	_write_destination_metrics(world, occupancy, location_total, metrics)
	# 利用率的硬天花板是人口，不是地点数：40 人无论怎么散也占不满 47 个目的地。
	# 不给出这个分母，就会把"人口不够"误读成"世界是鬼城"。
	var destination_ceiling: int = mini(int(metrics.get("destination_location_count", 0)), alive_count)
	metrics["destination_utilization_ceiling"] = destination_ceiling
	metrics["destination_utilization_vs_ceiling"] = (
		0.0 if destination_ceiling <= 0
		else float(int(metrics.get("occupied_destination_count", 0))) / float(destination_ceiling)
	)
	metrics["occupied_subgrid_count"] = occupied_subgrids.size()
	metrics["hotspot_location_runtime_id"] = String(hotspot["key"]).to_int()
	metrics["hotspot_character_count"] = int(hotspot["count"])
	var cache: Dictionary = SGS.path_cache_stats()
	var hits: int = int(cache.get("hits", 0))
	var misses: int = int(cache.get("misses", 0))
	var queries: int = hits + misses
	metrics["path_cache_size"] = int(cache.get("size", 0))
	metrics["path_query_count"] = queries
	metrics["path_cache_hits"] = hits
	metrics["path_cache_misses"] = misses
	metrics["path_cache_hit_ratio"] = 0.0 if queries <= 0 else float(hits) / float(queries)
	_evaluate_spatial_findings(report, metrics)


## 锚点 E 真实标尺（2A 目的地分母 + 2B 时间积分覆盖）。
## 快照利用率回答"此刻有多少目的地有人"，覆盖率回答"整段历史里这张图被用过多少"，
## 从未踏足计数回答"有多少内容点是纯装饰"。三者缺一都会把人烟密度问题读错。
func _write_destination_metrics(world: Variant, occupancy: Dictionary, location_total: int, metrics: Dictionary) -> void:
	var destination_ids: Dictionary = {}
	var destination_type_total: Dictionary = {}
	for location_runtime_id: int in world.map_state.get_all_location_runtime_ids():
		var location: Variant = world.map_state.get_location(location_runtime_id)
		if location == null or NON_DESTINATION_LOCATION_TYPES.has(location.location_type):
			continue
		destination_ids[location_runtime_id] = true
		var type_key: String = String(location.location_type)
		destination_type_total[type_key] = int(destination_type_total.get(type_key, 0)) + 1
	var destination_total: int = destination_ids.size()
	var occupied_destinations: int = 0
	for raw_key: Variant in occupancy.keys():
		if destination_ids.has(String(raw_key).to_int()):
			occupied_destinations += 1
	metrics["destination_location_count"] = destination_total
	metrics["destination_type_count"] = destination_type_total
	metrics["occupied_destination_count"] = occupied_destinations
	metrics["destination_utilization_ratio"] = (
		0.0 if destination_total <= 0 else float(occupied_destinations) / float(destination_total)
	)
	var sampled: bool = _coverage_sample_count > 0
	var covered_locations: int = occupancy.size()
	var covered_destinations: int = occupied_destinations
	var never_visited_by_type: Dictionary = destination_type_total.duplicate()
	if sampled:
		covered_locations = _coverage_ever_occupied.size()
		covered_destinations = 0
		for location_runtime_id: int in _coverage_ever_occupied.keys():
			if destination_ids.has(location_runtime_id):
				covered_destinations += 1
	for location_runtime_id: int in destination_ids.keys():
		var visited: bool = (
			_coverage_ever_occupied.has(location_runtime_id) if sampled
			else occupancy.has(str(location_runtime_id))
		)
		if not visited:
			continue
		var location2: Variant = world.map_state.get_location(location_runtime_id)
		if location2 == null:
			continue
		var type_key2: String = String(location2.location_type)
		never_visited_by_type[type_key2] = maxi(0, int(never_visited_by_type.get(type_key2, 0)) - 1)
	metrics["location_coverage_sampled"] = sampled
	metrics["location_coverage_sample_count"] = _coverage_sample_count
	metrics["location_coverage_ratio"] = (
		0.0 if location_total <= 0 else float(covered_locations) / float(location_total)
	)
	metrics["destination_coverage_ratio"] = (
		0.0 if destination_total <= 0 else float(covered_destinations) / float(destination_total)
	)
	metrics["never_visited_destination_count"] = maxi(0, destination_total - covered_destinations)
	metrics["never_visited_destination_by_type"] = never_visited_by_type


func _evaluate_spatial_findings(report: Dictionary, metrics: Dictionary) -> void:
	var warnings: Array[String] = report["warnings"]
	var failures: Array[String] = report["failures"]
	var movement_ratio: float = float(metrics.get("movement_time_ratio", 0.0))
	if movement_ratio > MOVEMENT_TIME_FAILURE_RATIO:
		failures.append("移动占用了 %.1f%% 的行为时间，世界已被赶路淹没。" % [100.0 * movement_ratio])
	elif movement_ratio > MOVEMENT_TIME_WARNING_RATIO:
		warnings.append("移动时间占比 %.1f%%，高于 %.0f%% 的预算警戒线。" % [100.0 * movement_ratio, 100.0 * MOVEMENT_TIME_WARNING_RATIO])
	var in_transit_ratio: float = float(metrics.get("in_transit_ratio", 0.0))
	if in_transit_ratio > IN_TRANSIT_WARNING_RATIO:
		warnings.append("同一时刻 %.1f%% 的人物处于在途状态。" % [100.0 * in_transit_ratio])
	var pillars: Array = [
		["修炼升阶", float(metrics.get("pillar_ratio_cultivation", 0.0))],
		["资源功法装备", float(metrics.get("pillar_ratio_acquisition", 0.0))],
		["社交换信息", float(metrics.get("pillar_ratio_social", 0.0))],
	]
	for entry: Array in pillars:
		if float(entry[1]) > PILLAR_BALANCE_WARNING_RATIO:
			warnings.append("行为时间三大块偏离 1:1:1 设计思想：%s 占 %.1f%%。" % [String(entry[0]), 100.0 * float(entry[1])])
	# 锚点 E：分母只算内容目的地（travel_anchor 是导航锚点，本来就不该有人常驻）。
	var destination_total: int = int(metrics.get("destination_location_count", 0))
	var destination_utilization: float = float(metrics.get("destination_utilization_ratio", 0.0))
	if destination_total > 0 and destination_utilization < DESTINATION_UTILIZATION_WARNING_RATIO:
		warnings.append("此刻仅 %.1f%% 的内容目的地有人驻留（共 %d 个目的地），人烟密度偏低。" % [
			100.0 * destination_utilization, destination_total,
		])
	# 时间积分口径只在接了逐月采样器时才有意义，未采样时不报（避免用单帧冒充历史）。
	if destination_total > 0 and bool(metrics.get("location_coverage_sampled", false)):
		var coverage: float = float(metrics.get("destination_coverage_ratio", 0.0))
		if coverage < DESTINATION_COVERAGE_WARNING_RATIO:
			warnings.append("整段观察期内只有 %.1f%% 的内容目的地被踏足过，%d 个目的地从未有人到过。" % [
				100.0 * coverage, int(metrics.get("never_visited_destination_count", 0)),
			])
	var queries: int = int(metrics.get("path_query_count", 0))
	var hit_ratio: float = float(metrics.get("path_cache_hit_ratio", 0.0))
	if queries >= PATH_CACHE_QUERY_SAMPLE_FLOOR and hit_ratio < PATH_CACHE_HIT_WARNING_RATIO:
		warnings.append("路径缓存命中率 %.1f%%（查询 %d 次），低于 %.0f%% 预算。" % [100.0 * hit_ratio, queries, 100.0 * PATH_CACHE_HIT_WARNING_RATIO])


func _access_world(session: RefCounted) -> Variant:
	if session == null or not session.has_method("get_world_state_reference"):
		return null
	return session.get_world_state_reference()


func _dominant_count(counts: Dictionary) -> Dictionary:
	var best_key := ""
	var best_count := 0
	var keys: Array = counts.keys()
	DETERMINISTIC_SORT.mixed_string_keys_in_place(keys)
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
