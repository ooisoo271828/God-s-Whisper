extends SceneTree

## G6 关系网络生长探针：0 干预跑 N 月，逐年采样关系网络统计，输出 REL_SNAPSHOT JSON。
## 用途：B3 体验验收 —— 验证新评分内核下关系网络是否自然生长（rel_total 单调上升、
## 互惠对出现、信任分化），而非脚本预编排。
## 用法：--seed=271828 --months=124

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const PHASES_PER_MONTH: int = 6


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var seed: int = 271828
	var months: int = 124
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			seed = int(arg.get_slice("=", 1))
		elif arg.begins_with("--months="):
			months = int(arg.get_slice("=", 1))
	var result := _run_probe(seed, months)
	print("REL_SNAPSHOT %s" % JSON.stringify(result))
	quit(0 if bool(result.get("completed", false)) else 1)


func _run_probe(seed: int, months: int) -> Dictionary:
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(seed)
	if not errors.is_empty():
		return {"completed": false, "error": " | ".join(errors)}
	var controller: RefCounted = RUN_CONTROLLER_SCRIPT.new(session)
	if not controller.set_display_speed(&"instant") or not controller.run_continuously():
		return {"completed": false, "error": "controller_start_failed"}
	var world: Variant = session.get_world_state_reference()
	var series: Array[Dictionary] = []
	var sample_points: Array[int] = [0]
	var step: int = 12
	while sample_points[-1] + step <= months:
		sample_points.append(sample_points[-1] + step)
	if sample_points[-1] != months:
		sample_points.append(months)
	for month: int in range(months):
		for phase: int in range(PHASES_PER_MONTH):
			if not controller.update(0.0):
				return {"completed": false, "error": "update_failed_at_%d" % (month * PHASES_PER_MONTH + phase)}
		if month + 1 in sample_points:
			series.append(_snapshot(world, month + 1))
	controller.pause()
	return {
		"completed": true,
		"months": months,
		"seed": seed,
		"series": series,
	}


## 单月快照：关系总量 / 人物关系 / 组织关系 / 人均 / 信任与亲近均值 / 互惠对。
func _snapshot(world: Variant, month: int) -> Dictionary:
	var rel_total: int = 0
	var char_rel: int = 0
	var org_rel: int = 0
	var trust_sum: int = 0
	var closeness_sum: int = 0
	var trust_count: int = 0
	var alive: Array[int] = []
	var char_rel_pairs: Dictionary = {}  # "a<b" -> [a, b] 双向边（只计 character 目标）
	for runtime_id: int in world.characters.get_runtime_ids():
		var c: Variant = world.characters.get_character(runtime_id)
		if c == null or c.life_state != &"alive":
			continue
		alive.append(runtime_id)
		var relationships: Array = c.decision_state.relationships
		for rel: Variant in relationships:
			rel_total += 1
			trust_sum += int(rel.trust)
			closeness_sum += int(rel.closeness)
			trust_count += 1
			if rel.target_kind == &"character":
				char_rel += 1
				var a: int = int(rel.target_runtime_id)
				var b: int = runtime_id
				var key: String = "%d<%d" % [mini(a, b), maxi(a, b)]
				if not char_rel_pairs.has(key):
					char_rel_pairs[key] = []
				var pair: Array = char_rel_pairs[key]
				if not pair.has(a):
					pair.append(a)
				if not pair.has(b):
					pair.append(b)
			elif rel.target_kind == &"organization":
				org_rel += 1
	var reciprocal: int = 0
	for key: String in char_rel_pairs.keys():
		if (char_rel_pairs[key] as Array).size() >= 2:
			reciprocal += 1
	return {
		"alive_count": alive.size(),
		"avg_closeness": 0.0 if trust_count == 0 else snappedf(float(closeness_sum) / float(trust_count), 0.01),
		"avg_trust": 0.0 if trust_count == 0 else snappedf(float(trust_sum) / float(trust_count), 0.01),
		"char_rel": char_rel,
		"month": month,
		"org_rel": org_rel,
		"per_capita": 0.0 if alive.is_empty() else snappedf(float(rel_total) / float(alive.size()), 0.01),
		"reciprocal_pairs": reciprocal,
		"rel_total": rel_total,
	}
