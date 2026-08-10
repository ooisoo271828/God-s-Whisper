extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const PLANNING_SYSTEM_SCRIPT := preload("res://src/sim/systems/phases/character_planning_system.gd")
const STIMULUS_SCRIPT := preload("res://src/sim/planning/character_issue_stimulus.gd")
const FACTORY_SCRIPT := preload("res://src/sim/planning/character_issue_factory.gd")
const PRIORITY_SCRIPT := preload("res://src/sim/planning/issue_priority_resolver.gd")
const DEPTH_SCRIPT := preload("res://src/sim/planning/planning_depth_resolver.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		return ["M2.2议题测试配置加载失败：%s" % " | ".join(config_result.errors)]
	var calendar := CalendarService.new()
	var calendar_errors := calendar.load_default_tables()
	if not calendar_errors.is_empty():
		return ["M2.2议题测试历法加载失败：%s" % " | ".join(calendar_errors)]
	var world := WorldState.new()
	world.initialize(2202, config_result.catalog.data_version, config_result.catalog.manifest_hash)
	var bootstrap_errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, config_result.catalog)
	if not bootstrap_errors.is_empty():
		return ["M2.2议题测试建局失败：%s" % " | ".join(bootstrap_errors)]
	var system := PLANNING_SYSTEM_SCRIPT.new(calendar, config_result.catalog)
	var first_errors: Array[String] = system.execute(world)
	_expect_true(failures, first_errors.is_empty(), "首次人物规划应成功。")
	_expect_equal(failures, system.drain_domain_event_specs().size(), 1, "每月人物规划只应产生一个批量领域事件规格。")
	var character: Variant = world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	var decision: Variant = character.decision_state
	# Pkg-0：每月自省扫描（gap 驱动）补充 G3/G6 议题——首次规划不再只有 2 个议题，
	# 改为校验"既有刺激议题 + 新增 gap 议题"均存在，且数量合理（≥3）。
	_expect_true(failures, _has_issue_type(decision.issues, &"issue_no_valid_plan"), "首次规划应生成缺少计划议题。")
	_expect_true(failures, _has_issue_type(decision.issues, &"issue_cultivation_development"), "首次规划应生成修行发展议题。")
	_expect_true(failures, _has_issue_type(decision.issues, &"issue_social_bond") or _has_issue_type(decision.issues, &"issue_information_gap"), "每月自省扫描应生成 G3/G6 gap 驱动议题。")
	_expect_true(failures, decision.issues.size() >= 3, "首次规划议题数应包含既有刺激与自省扫描议题。")
	_expect_equal(failures, decision.last_planning_depth, &"deep_replan", "缺少有效计划首次出现应触发深度重规划。")
	_expect_true(failures, not decision.current_strategy_definition_id.is_empty(), "首次深度规划后应建立有效策略。")
	var original_ids: Array[int] = _issue_ids(decision.issues)
	world.apply_time_advance(calendar.get_next_month_start_tick(world.absolute_sim_tick) - world.absolute_sim_tick)
	world.flow_state.month_index = 1
	var second_errors: Array[String] = system.execute(world)
	_expect_true(failures, second_errors.is_empty(), "次月人物规划应成功。")
	_expect_equal(failures, _issue_ids(decision.issues), original_ids, "重复刺激必须合并，不得按月复制议题。")
	_expect_equal(failures, decision.last_planning_depth, &"continue_existing", "月份变化且议题无实质修订时只能延续既有计划。")
	for issue: Variant in decision.issues:
		if issue.issue_type_id == &"issue_no_valid_plan":
			_expect_equal(failures, issue.status, &"resolved", "计划建立后缺少计划议题应关闭。")
			_expect_equal(failures, issue.occurrence_count, 1, "已关闭的缺少计划议题不得再次出现。")
		elif issue.issue_type_id == &"issue_cultivation_development":
			_expect_equal(failures, issue.occurrence_count, 2, "持续修炼议题应累计出现次数。")

	var factory := FACTORY_SCRIPT.new()
	var emergency: Variant = _make_emergency(character.runtime_id)
	var created: Dictionary = factory.upsert_issue(world, character, emergency)
	var emergency_issue: Variant = created["issue"]
	_expect_true(failures, bool(created["created"]), "新紧急议题应被创建。")
	_expect_equal(failures, PRIORITY_SCRIPT.new().select_highest(decision.issues).runtime_id, emergency_issue.runtime_id, "紧急议题必须压过计划和自由议题。")
	var duplicate: Dictionary = factory.upsert_issue(world, character, emergency)
	_expect_equal(failures, duplicate["issue"].runtime_id, emergency_issue.runtime_id, "同合并键刺激必须返回原议题。")
	_expect_equal(failures, emergency_issue.revision, 1, "完全相同的重复刺激不得抬升修订号。")
	emergency.evidence = {"severity": 2}
	var revised: Dictionary = factory.upsert_issue(world, character, emergency)
	_expect_true(failures, bool(revised["updated"]), "证据实质变化应修订议题。")
	_expect_equal(failures, emergency_issue.revision, 2, "实质变化应将议题修订号递增一次。")
	var depth: Dictionary = DEPTH_SCRIPT.new().resolve(decision, emergency_issue, 1)
	_expect_equal(failures, depth["depth"], &"local_repair", "要求局部修补的新修订议题应得到局部规划深度。")
	emergency_issue.status = &"resolved"
	emergency_issue.close_reason_code = &"recovery_completed"
	var reopened: Dictionary = factory.upsert_issue(world, character, emergency)
	_expect_true(failures, not bool(reopened["created"]) and bool(reopened["updated"]), "已关闭的同合并键议题再次发生时应重新打开，不得新建重复历史条目。")
	_expect_equal(failures, reopened["issue"].runtime_id, emergency_issue.runtime_id, "重新发生的议题必须复用原运行ID。")
	_expect_equal(failures, emergency_issue.status, &"new", "重新发生的历史议题应恢复为新建议题。")
	_expect_equal(failures, emergency_issue.close_reason_code, &"", "议题重新打开时必须清除旧关闭原因。")
	_expect_equal(failures, emergency_issue.revision, 3, "重新打开属于实质修订，应递增修订号。")
	return failures


func _make_emergency(character_runtime_id: int) -> Variant:
	var stimulus := STIMULUS_SCRIPT.new()
	stimulus.issue_type_id = &"issue_injury_recovery"
	stimulus.category = &"survival"
	stimulus.source_kind = &"self_state"
	stimulus.subject_runtime_id = character_runtime_id
	stimulus.priority_tier = &"emergency"
	stimulus.required_planning_depth = &"local_repair"
	stimulus.reason_code = &"injury_detected"
	stimulus.evidence = {"severity": 1}
	return stimulus


func _issue_ids(issues: Array) -> Array[int]:
	var result: Array[int] = []
	for issue: Variant in issues:
		result.append(issue.runtime_id)
	result.sort()
	return result


func _has_issue_type(issues: Array, issue_type_id: StringName) -> bool:
	for issue: Variant in issues:
		if issue.issue_type_id == issue_type_id:
			return true
	return false


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
