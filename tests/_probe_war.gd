extends SceneTree
## 36 月领地战验证探针：统计宣战/结算/胜负/覆盖情况（修复后）

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var session := SimulationSession.new()
	var errors := session.initialize(271828)
	if not errors.is_empty():
		printerr("PROBE_WAR INIT_FAIL: " + " | ".join(errors))
		quit(2)
		return
	var controller := SimulationRunController.new(session)
	controller.set_display_speed(&"instant")
	controller.run_continuously()
	for i in range(120 * 6):
		if not controller.update(0.0):
			printerr("PROBE_WAR PHASE_FAIL month=%d" % (i / 6))
			quit(2)
			return
	controller.pause()
	var ws: Variant = session.get_world_state_reference()
	var events: Array = ws.event_store.to_canonical_array()
	var declared := 0
	var won := 0
	var defended := 0
	var lost := 0
	var gained := 0
	var war_targets := {}
	for ev: Dictionary in events:
		var et: String = ev.get("event_type", "")
		match et:
			"territory_war_declared":
				declared += 1
				var cell: int = int(ev.get("structured_payload", {}).get("cell_runtime_id", 0))
				war_targets[cell] = int(war_targets.get(cell, 0)) + 1
			"territory_war_won":
				won += 1
			"territory_war_defended":
				defended += 1
			"organization_territory_lost":
				lost += 1
			"organization_territory_gained":
				gained += 1
	print("PROBE_WAR declared=%d won=%d defended=%d lost=%d gained=%d" % [declared, won, defended, lost, gained])
	# 已结算战争的 damage 统计（从事件流无法直接取 war 状态，这里统计 settlement 相关事件）
	var settle_evts := 0
	var rank_evts := 0
	for ev2: Dictionary in events:
		var et2: String = ev2.get("event_type", "")
		if et2 == "war_contribution_rewarded":
			settle_evts += 1
		elif et2 == "war_contribution_ranking":
			rank_evts += 1
	print("PROBE_WAR_SETTLE_REWARDS=%d" % settle_evts)
	print("PROBE_WAR_RANKINGS=%d" % rank_evts)
	print("PROBE_WAR target_dist=%s" % str(war_targets))
	print("PROBE_WAR unresolved=%d" % maxi(0, declared - won - defended))
	# 战争内部状态（攻方是否有人参战）
	var ws2: Variant = session.get_world_state_reference()
	if ws2.territory_wars != null:
		print("PROBE_WAR active_wars=%d" % ws2.territory_wars.size())
		for key: Variant in ws2.territory_wars.keys():
			var w: Dictionary = ws2.territory_wars[key]
			print("PROBE_WAR war cell=%s finished=%s participant_damage=%s guard_hp=%s" % [
				key, w.get("finished"), w.get("participant_damage"), w.get("guard_hp")])
	# 查所有角色的 war 任务 commitment 状态
	var all_commits: Array = []
	for cid2: Variant in ws2.characters.get_runtime_ids():
		var ch: Variant = ws2.characters.get_character(int(cid2))
		if ch == null or ch.decision_state == null:
			continue
		for cm: RefCounted in ch.decision_state.organization_task_commitments:
			var cm_task: Variant = ws2.organizations.get_task(cm.organization_task_runtime_id)
			if cm_task != null and (cm_task.task_type == &"war_attack" or cm_task.task_type == &"war_defend"):
				all_commits.append("char=%d task=%d stage=%s status=%s pos=%d task_loc=%d" % [int(cid2), cm.organization_task_runtime_id, cm.stage, cm.status, ch.location_runtime_id, cm_task.target_location_runtime_id])
	if not all_commits.is_empty():
		print("PROBE_WAR_COMMIT %s" % str(all_commits))
	# 查宗门 war 任务发布/认领状态
	var org_list: Array = world_state_to_orgs(session)
	for org: Variant in org_list:
		var war_tasks: Array = []
		for t: RefCounted in org.tasks:
			if t.task_type == &"war_attack" or t.task_type == &"war_defend":
				var slot_desc: Array = []
				for s: RefCounted in org.task_participant_slots:
					if s.task_runtime_id == t.runtime_id:
						slot_desc.append("slot_status=%s delivered=%s elig=%d rc=%s" % [s.status, s.delivered_character_runtime_ids.size(), s.eligible_character_runtime_ids.size(), s.last_result_code])
				war_tasks.append("id=%d type=%s status=%s rc=%s %s" % [t.runtime_id, t.task_type, t.status, t.last_result_code, str(slot_desc)])
		if not war_tasks.is_empty():
			print("PROBE_WAR_TASK org=%s %s" % [org.display_name, str(war_tasks)])
	# 宗门资源（判断 120 成本是否成为门槛）
	var orgs: Array = world_state_to_orgs(session)
	for org: Variant in orgs:
		print("PROBE_WAR_ORG %s qi=%s rice=%s members=%d active=%s" % [
			org.display_name, org.resources.get("immortal_qi_units"), org.resources.get("immortal_rice_units"),
			org.member_character_runtime_ids.size(), org.lifecycle_status])
	quit(0)

func world_state_to_orgs(session) -> Array:
	var ws: Variant = session.get_world_state_reference()
	var result: Array = []
	for org_id: int in ws.organizations.get_runtime_ids():
		result.append(ws.organizations.get_organization(org_id))
	return result
