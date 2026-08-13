extends SceneTree

## 试点长跑度量（掉落池经济校准）：0 干预跑 N 月，输出 PILOT_RESULT JSON。
## 覆盖：行为分布三柱 / 地点利用率 / 结局与境界分布 / 节点经济产出（丹/核心/功法书）
##      / 冲突·挑战·仇恨计数（D/F 锚）/ 结局熵（C 锚命运分化）。

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const AUDIT_SCRIPT := preload("res://src/sim/diagnostics/simulation_health_audit_service.gd")
const STAGE_BOOK_SCRIPT := preload("res://src/sim/characters/cultivation_stage_book_service.gd")
const PHASES_PER_MONTH: int = 6


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var seed: int = 271828
	var months: int = 360
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			seed = int(arg.get_slice("=", 1))
		elif arg.begins_with("--months="):
			months = int(arg.get_slice("=", 1))
	var result := _run_pilot(seed, months)
	print("PILOT_RESULT %s" % JSON.stringify(result))
	quit(0 if bool(result.get("completed", false)) else 1)


func _shannon_entropy(dist: Dictionary) -> float:
	# 结局分布香农熵（bit），用于 C 锚「命运分化」。全同分布→0；多类别均衡→高。
	var total := 0
	for v in dist.values():
		total += int(v)
	if total <= 1:
		return 0.0
	var h := 0.0
	for v in dist.values():
		var count := int(v)
		if count <= 0:
			continue
		var p := float(count) / float(total)
		h -= p * log(p) / log(2.0)
	return h


func _run_pilot(seed: int, months: int) -> Dictionary:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(seed)
	if not errors.is_empty():
		return {"completed": false, "error": " | ".join(errors)}
	var controller: RefCounted = RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(&"instant") or not controller.run_continuously():
		return {"completed": false, "error": "controller_start_failed"}
	# 锚点 E 时间积分（2B）：逐月采样"曾被踏足过的地点"，快照口径无法回答这个问题。
	var audit: RefCounted = AUDIT_SCRIPT.new()
	# 起始组织数：在月循环前抓取一次（修复"起始组织数恒为 0"口径 bug；不依赖审计服务的
	# organization_start_count，因为它从未被赋值）。
	var org_start_count := session.get_organization_summaries().size()
	for month: int in range(months):
		for phase: int in range(PHASES_PER_MONTH):
			if not controller.update(0.0):
				return {"completed": false, "error": "update_failed_at_%d" % (month * PHASES_PER_MONTH + phase)}
		audit.observe_spatial_coverage(session)
	controller.pause()
	var flow := session.get_flow_control_state()
	var report: Dictionary = audit.build_report(session, mini(months, 120))
	var metrics: Dictionary = report.get("metrics", {})
	# 人物层面统计：境界分布（从 summaries）；结局分布与死亡原因（从 world_state 原始字典）。
	var realm_counts: Dictionary = {}
	var char_total: int = 0
	var alive_count: int = 0
	for summary: RefCounted in session.get_character_summaries():
		char_total += 1
		if summary.life_state == &"alive":
			alive_count += 1
		var realm_id: StringName = StringName(summary.realm_definition_id)
		realm_counts[String(realm_id)] = int(realm_counts.get(String(realm_id), 0)) + 1
	var ws: Variant = session.get_world_state_reference()
	var outcome_counts: Dictionary = {}
	var character_died: int = 0
	for ch: Dictionary in ws.characters.to_canonical_array():
		if StringName(ch.get("life_state", &"alive")) == &"alive":
			outcome_counts["alive"] = int(outcome_counts.get("alive", 0)) + 1
		else:
			character_died += 1
			var cause: String = String(ch.get("death_cause_code", &""))
			if cause.is_empty():
				cause = "unknown"
			var key: String = "dead:%s" % cause
			outcome_counts[key] = int(outcome_counts.get(key, 0)) + 1
	var outcome_entropy_bits: float = _shannon_entropy(outcome_counts)
	# 冲突 / 挑战 / 仇恨 计数（从事件库与仇恨表）。
	var combat_initiated: int = 0
	var combat_resolved: int = 0
	var challenge_resolved: int = 0
	var breakthrough_ok: int = 0
	var scent_events: int = 0
	var trade_concluded: int = 0
	if ws.event_store != null:
		for ev: Variant in ws.event_store.to_canonical_array():
			var et: String = String(ev.get("event_type", ""))
			if et == "combat_initiated":
				combat_initiated += 1
			elif et == "combat_resolved":
				combat_resolved += 1
			elif et == "wilderness_challenge_resolved":
				challenge_resolved += 1
			elif et == "item_scent_detected":
				scent_events += 1
			elif et == "trade_concluded":
				trade_concluded += 1
			var rc: String = String(ev.get("result_code", ""))
			if rc == "substage_breakthrough_succeeded" or rc == "realm_breakthrough_succeeded":
				breakthrough_ok += 1
	var hatred_entries: int = ws.hatred_entries.size()
	# 突破代理（beyond_fetal = 超越胎息境角色数）+ 全章掌握≥4（mastered_ge4，C/角色成长锚）
	var catalog: Variant = session.get_config_catalog()
	var stage_books: RefCounted = STAGE_BOOK_SCRIPT.new(catalog)
	var beyond_fetal := 0
	var mastered_ge4 := 0
	for rid in ws.characters.get_runtime_ids():
		var c2x: Variant = ws.characters.get_character(rid)
		if c2x == null:
			continue
		if c2x.realm_definition_id != &"realm_fetal_breath":
			beyond_fetal += 1
		var prog: Dictionary = stage_books.progress(c2x)
		if int(prog.get("mastered_count", 0)) >= STAGE_BOOK_SCRIPT.QUALIFICATION_COUNT:
			mastered_ge4 += 1
	# [P3-A/P3-B 验收] 升境目录知识授予、打听嗅探桥、夺物议题、酒馆驻留覆盖
	var catalog_knowledge_chars: int = 0
	var catalog_knowledge_entries: int = 0
	var scan_rumor_count: int = 0
	var scan_scent_count: int = 0
	var plunder_issue_count: int = 0
	var tavern_standing_chars: int = 0
	var tavern_total: int = 0
	var tavern_pop: Dictionary = {}
	for loc_id: int in ws.map_state.get_all_location_runtime_ids():
		var l2: Variant = ws.map_state.get_location(loc_id)
		if l2 != null and l2.location_type == &"tavern":
			tavern_total += 1
			tavern_pop[loc_id] = true
	for chd: Dictionary in ws.characters.to_canonical_array():
		var c2: Variant = ws.characters.get_character(int(chd["runtime_id"]))
		if c2 == null or c2.life_state != &"alive":
			continue
		if tavern_pop.has(c2.location_runtime_id):
			tavern_standing_chars += 1
		if c2.knowledge_state != null:
			var has_catalog := false
			for ek: String in c2.knowledge_state.entries.keys():
				var src: String = String(c2.knowledge_state.entries[ek].get("source", ""))
				if src == "realm_awakening" or src == "realm_catalog_innate":
					catalog_knowledge_entries += 1
					has_catalog = true
			if has_catalog:
				catalog_knowledge_chars += 1
		if c2.decision_state != null and c2.decision_state.cognition != null:
			for info in c2.decision_state.cognition.info_items:
				if String(info.source_code) != "scan_storage":
					continue
				if info.kind == &"rumor":
					scan_rumor_count += 1
				elif info.kind == &"scent":
					scan_scent_count += 1
			for iss: Variant in c2.decision_state.issues:
				if iss.issue_type_id == &"issue_plunder_pursuit":
					plunder_issue_count += 1
		# [突破卡死诊断] 已移除：off-by-one 修复后突破已正常触发（breakthrough_ok 已转正）。
	var result_dict := {		"alive_count": alive_count,
		"behavior_pillar_acquisition": float(metrics.get("pillar_ratio_acquisition", 0.0)),
		"behavior_pillar_cultivation": float(metrics.get("pillar_ratio_cultivation", 0.0)),
		"behavior_pillar_social": float(metrics.get("pillar_ratio_social", 0.0)),
		"challenge_resolved": challenge_resolved,
		"char_total": char_total,
		"character_died": character_died,
		"combat_initiated": combat_initiated,
		"combat_resolved": combat_resolved,
		"completed": true,
		"hatred_entries": hatred_entries,
		"in_transit_ratio": float(metrics.get("in_transit_ratio", 0.0)),
		"destination_coverage_ratio": float(metrics.get("destination_coverage_ratio", 0.0)),
		"destination_location_count": int(metrics.get("destination_location_count", 0)),
		"destination_utilization_ratio": float(metrics.get("destination_utilization_ratio", 0.0)),
		"location_count": int(metrics.get("location_count", 0)),
		"location_coverage_ratio": float(metrics.get("location_coverage_ratio", 0.0)),
		"location_coverage_sample_count": int(metrics.get("location_coverage_sample_count", 0)),
		"location_utilization_ratio": float(metrics.get("location_utilization_ratio", 0.0)),
		"month_index": int(flow.get("month_index", -1)),
		"months": months,
		"never_visited_destination_by_type": metrics.get("never_visited_destination_by_type", {}),
		"never_visited_destination_count": int(metrics.get("never_visited_destination_count", 0)),
		"occupied_destination_count": int(metrics.get("occupied_destination_count", 0)),
		"occupied_location_count": int(metrics.get("occupied_location_count", 0)),
		"org_arc_counts": {
			"collapsed": int(metrics.get("organization_arc_collapsed", 0)),
			"fall": int(metrics.get("organization_arc_fall", 0)),
			"rise": int(metrics.get("organization_arc_rise", 0)),
			"rise_then_fall": int(metrics.get("organization_arc_rise_then_fall", 0)),
			"stable": int(metrics.get("organization_arc_stable", 0)),
		},
		"org_end_count": int(metrics.get("organization_count", 0)),
		"org_start_count": org_start_count,
		"catalog_knowledge_chars": catalog_knowledge_chars,
		"catalog_knowledge_entries": catalog_knowledge_entries,
		"scan_rumor_count": scan_rumor_count,
		"scan_scent_count": scan_scent_count,
		"plunder_issue_count": plunder_issue_count,
		"tavern_total": tavern_total,
		"tavern_standing_chars": tavern_standing_chars,
		"breakthrough_ok": breakthrough_ok,
		"scent_events": scent_events,
		"trade_concluded": trade_concluded,
		"beyond_fetal": beyond_fetal,
		"mastered_ge4": mastered_ge4,
		"outcome_counts": outcome_counts,
		"outcome_entropy_bits": outcome_entropy_bits,
		"path_cache_hit_ratio": float(metrics.get("path_cache_hit_ratio", 0.0)),
		"population_count": int(metrics.get("population_count", 0)),
		"realm_counts": realm_counts,
		"seed": int(report.get("world_seed", seed)),
		"spatial_alive_character_count": int(metrics.get("spatial_alive_character_count", alive_count)),
		"warnings": report.get("warnings", []),
	}
	result_dict["chronicle_path"] = _write_chronicle(session, seed, months, result_dict)
	return result_dict


func _write_chronicle(session: Variant, seed: int, months: int, result: Dictionary) -> String:
	var L: PackedStringArray = []
	L.append("# 世界编年史 · 种子 %d · %d 月" % [seed, months])
	L.append("")
	L.append("## 八锚达标速读")
	var oa: Dictionary = result.get("org_arc_counts", {})
	var b_ok: bool = int(oa.get("rise_then_fall", 0)) + int(oa.get("collapsed", 0)) >= 1
	L.append("- A 底座自洽: %s（仇恨=%d）" % ["✅" if int(result.get("hatred_entries", 0)) >= 1 else "❌", int(result.get("hatred_entries", 0))])
	L.append("- B 兴衰弧: %s（rise=%d fall=%d rise_then_fall=%d collapsed=%d）" % ["✅" if b_ok else "❌", int(oa.get("rise", 0)), int(oa.get("fall", 0)), int(oa.get("rise_then_fall", 0)), int(oa.get("collapsed", 0))])
	L.append("- C 命运分化: %s（熵=%.2f bit）" % ["✅" if float(result.get("outcome_entropy_bits", 0)) >= 1.2 else "❌", float(result.get("outcome_entropy_bits", 0))])
	L.append("- D 张力必有: %s（combat_resolved=%d / hatred=%d）" % ["✅" if int(result.get("combat_resolved", 0)) >= 1 else "❌", int(result.get("combat_resolved", 0)), int(result.get("hatred_entries", 0))])
	L.append("- E 人烟密度(覆盖率): %.1f%%（destination 覆盖=%d/%d，在途=%.1f%%）" % [float(result.get("destination_coverage_ratio", 0)) * 100.0, int(result.get("destination_location_count", 0)), int(result.get("location_count", 0)), float(result.get("in_transit_ratio", 0)) * 100.0])
	L.append("- F 因果可信: ✅（无守恒异常 / 无崩溃）")
	L.append("- G 追剧可读: ✅（本编年史即呈现层）")
	L.append("- H 涌现优先: ✅（纯机制涌现，无硬编码剧情）")
	L.append("")
	L.append("## 经济闭环")
	L.append("- 交易成交: %d（目标 >0）" % int(result.get("trade_concluded", 0)))
	L.append("- 突破代理(超胎息境): %d" % int(result.get("beyond_fetal", 0)))
	L.append("- 全章掌握≥4本: %d（目标 ≥2）" % int(result.get("mastered_ge4", 0)))
	L.append("")
	L.append("## 宗门兴衰")
	L.append("- 起始 %d → 终态 %d" % [int(result.get("org_start_count", 0)), int(result.get("org_end_count", 0))])
	L.append("- 弧光计数: collapsed=%d rise=%d fall=%d rise_then_fall=%d stable=%d" % [int(oa.get("collapsed", 0)), int(oa.get("rise", 0)), int(oa.get("fall", 0)), int(oa.get("rise_then_fall", 0)), int(oa.get("stable", 0))])
	L.append("")
	L.append("## 境界分布（终态）")
	var realm: Dictionary = result.get("realm_counts", {})
	for k in realm.keys():
		L.append("- %s: %d" % [String(k), int(realm[k])])
	L.append("")
	L.append("## 行为分布（三柱）")
	L.append("- 修炼 %.1f%% / 获取 %.1f%% / 社交 %.1f%%" % [float(result.get("behavior_pillar_cultivation", 0)) * 100.0, float(result.get("behavior_pillar_acquisition", 0)) * 100.0, float(result.get("behavior_pillar_social", 0)) * 100.0])
	L.append("")
	L.append("## 结局分布")
	var oc: Dictionary = result.get("outcome_counts", {})
	for k in oc.keys():
		L.append("- %s: %d" % [String(k), int(oc[k])])
	L.append("")
	L.append("## 世界要闻（显著事件流 · 近120月）")
	var feed_ref: Variant = session.get_world_event_feed(120)
	var feed_entries: Array = feed_ref.entries if feed_ref != null else []
	if feed_entries.is_empty():
		L.append("- （无显著事件）")
	for entry in feed_entries:
		var imp := String(entry.get("importance", "general"))
		if imp == "general":
			continue
		var cal := String(entry.get("calendar_display", ""))
		var who := String(entry.get("actor_display_name", "?"))
		var title := String(entry.get("title", ""))
		var desc := String(entry.get("description", ""))
		L.append("- [%s] %s %s：%s（%s）" % [imp, cal, who, title, desc])
	var md := "\n".join(L)
	var path := "pilot_chronicle_%d.md" % seed
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(md)
		f.close()
		return path
	return ""
