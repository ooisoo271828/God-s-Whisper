extends RefCounted

const RUN_CONTROLLER_SCRIPT := preload("res://src/app/simulation_run_controller.gd")
const LEGALITY_FILTER_SCRIPT := preload("res://src/sim/planning/strategy_legality_filter.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var session := SimulationSession.new()
	var errors: Array[String] = session.initialize(2303)
	if not errors.is_empty():
		return ["M2.3策略规划测试初始化失败：%s" % " | ".join(errors)]
	var controller := RUN_CONTROLLER_SCRIPT.new(session)
	controller.run_to_next_month_boundary()
	var summaries: Array[RefCounted] = session.get_character_summaries()
	var first_ids_by_character: Dictionary = {}
	for summary: RefCounted in summaries:
		var detail: RefCounted = session.get_character_detail(summary.runtime_id)
		_expect_true(failures, detail.current_bottleneck_runtime_id > 0, "%s首月应识别主瓶颈。" % summary.display_name)
		_expect_true(failures, detail.current_strategy_runtime_id > 0, "%s首月应选择策略。" % summary.display_name)
		_expect_equal(failures, _active_count(detail.rolling_plan_steps), 1, "%s应只有一个活跃滚动步骤。" % summary.display_name)
		_expect_equal(failures, _active_count(detail.commitments), 1, "%s应只有一个活跃预留。" % summary.display_name)
		_expect_true(failures, detail.last_strategy_planning.get("candidates", []).size() >= 2, "%s应保留至少两个策略候选解释。" % summary.display_name)
		var no_plan_issue := _find_issue(detail.issues, &"issue_no_valid_plan")
		_expect_true(failures, not no_plan_issue.is_empty(), "%s应保留已关闭的缺计划议题供追溯。" % summary.display_name)
		if not no_plan_issue.is_empty():
			_expect_equal(failures, no_plan_issue["status"], "resolved", "%s计划建立后应关闭缺计划议题。" % summary.display_name)
			_expect_equal(failures, no_plan_issue["close_reason_code"], "plan_created", "%s缺计划议题应记录关闭原因。" % summary.display_name)
		first_ids_by_character[summary.runtime_id] = {
			"commitment": _active_runtime_id(detail.commitments),
			"step": _active_runtime_id(detail.rolling_plan_steps),
			"strategy": detail.current_strategy_runtime_id,
		}

	var pei := _detail_by_definition_id(session, summaries, &"character_pei_zhaochuan")
	var luo := _detail_by_definition_id(session, summaries, &"character_luo_jingchen")
	_expect_equal(failures, pei.current_strategy_definition_id, &"strategy_intensive_cultivation", "较冒险的裴照川应选择集中冲刺修为。")
	_expect_equal(failures, luo.current_strategy_definition_id, &"strategy_steady_cultivation", "谨慎的洛景尘应选择稳健积累修为。")
	_expect_true(failures, pei.last_strategy_planning.get("selected_score_factors", {}).has("risk_taking"), "策略解释应包含人格分项评分。")

	controller.run_to_next_month_boundary()
	for summary: RefCounted in summaries:
		var detail: RefCounted = session.get_character_detail(summary.runtime_id)
		var previous: Dictionary = first_ids_by_character[summary.runtime_id]
		_expect_equal(failures, detail.current_strategy_runtime_id, previous["strategy"], "%s月界不得重复创建或更换策略。" % summary.display_name)
		_expect_equal(failures, _runtime_id_count(detail.rolling_plan_steps, previous["step"]), 1, "%s原计划步骤必须保留且不得重复创建。" % summary.display_name)
		_expect_equal(failures, _runtime_id_count(detail.commitments, previous["commitment"]), 1, "%s原预留必须保留且不得重复创建。" % summary.display_name)
		_expect_true(failures, _active_count(detail.rolling_plan_steps) <= 1, "%s月界最多只能保留一个活跃滚动步骤。" % summary.display_name)
		_expect_true(failures, _active_count(detail.commitments) <= 1, "%s月界最多只能保留一个活跃预留。" % summary.display_name)
		var active_step_id: int = _active_runtime_id(detail.rolling_plan_steps)
		var active_commitment_id: int = _active_runtime_id(detail.commitments)
		_expect_true(failures, active_step_id == 0 or active_step_id == previous["step"], "%s未完成的计划步骤不得在月界被替换。" % summary.display_name)
		_expect_true(failures, active_commitment_id == 0 or active_commitment_id == previous["commitment"], "%s未完成的预留不得在月界被替换。" % summary.display_name)
	var second_pei := session.get_character_detail(pei.summary.runtime_id)
	_expect_equal(failures, second_pei.last_strategy_planning.get("selected_score_factors", {}).get("continuity_bonus"), 16, "现有策略应获得明确连续性优势。")

	var world: Variant = session.get_world_state_reference()
	var rogue: Variant = null
	if world != null:
		for runtime_id: int in world.characters.get_runtime_ids():
			var candidate_char: Variant = world.characters.get_character(runtime_id)
			if candidate_char != null and candidate_char.organization_runtime_id <= 0:
				rogue = candidate_char
				break
	if rogue == null:
		failures.append("M2.3测试需要至少一名无宗门人物来验证身份过滤。")
	else:
		var filter_result: Dictionary = LEGALITY_FILTER_SCRIPT.new().filter(
			world,
			rogue,
			[{
				"plan_step_kind": "organization_support",
				"requires_organization": true,
				"strategy_id": "strategy_illegal_without_organization",
			}]
		)
		_expect_equal(failures, filter_result["legal"].size(), 0, "散修不得通过要求宗门身份的策略合法性检查。")
		_expect_equal(failures, filter_result["rejected"][0]["reason_code"], "organization_membership_required", "非法候选应记录稳定拒绝原因。")
	return failures


func _detail_by_definition_id(session: SimulationSession, summaries: Array[RefCounted], definition_id: StringName) -> RefCounted:
	for summary: RefCounted in summaries:
		if summary.definition_id == definition_id:
			return session.get_character_detail(summary.runtime_id)
	return null


func _find_issue(issues: Array[Dictionary], issue_type_id: StringName) -> Dictionary:
	for issue: Dictionary in issues:
		if StringName(issue["issue_type_id"]) == issue_type_id:
			return issue
	return {}


func _active_count(objects: Array[Dictionary]) -> int:
	var result := 0
	for object: Dictionary in objects:
		if StringName(object["status"]) in [&"active", &"planned", &"ready", &"in_progress", &"blocked"]:
			result += 1
	return result


func _active_runtime_id(objects: Array[Dictionary]) -> int:
	for object: Dictionary in objects:
		if StringName(object["status"]) in [&"active", &"planned", &"ready", &"in_progress", &"blocked"]:
			return int(object["runtime_id"])
	return 0


func _runtime_id_count(objects: Array[Dictionary], runtime_id: int) -> int:
	var result := 0
	for object: Dictionary in objects:
		if int(object["runtime_id"]) == runtime_id:
			result += 1
	return result


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
