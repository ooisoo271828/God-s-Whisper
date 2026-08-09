class_name CharacterDecisionState
extends RefCounted

const MAX_LONG_TERM_GOALS: int = 5
const MAX_SECONDARY_ACTIVE_GOALS: int = 2
const PERSONALITY_SCRIPT := preload("res://src/sim/state/characters/character_personality_state.gd")
const COGNITION_SCRIPT := preload("res://src/sim/state/characters/character_cognition_state.gd")

var personality
var relationships: Array = []
var cognition
var life_axis_definition_id: StringName = &""
var life_axis_started_sim_tick: int = 0
var next_life_review_year_index: int = 1
var next_life_review_month_sequence: int = 1
var long_term_goals: Array = []
var primary_active_goal_runtime_id: int = 0
var secondary_active_goal_runtime_ids: Array[int] = []
var temporary_goal_runtime_ids: Array[int] = []
var bottlenecks: Array = []
var current_bottleneck_runtime_id: int = 0
var current_bottleneck_definition_id: StringName = &""
var strategies: Array = []
var current_strategy_runtime_id: int = 0
var current_strategy_definition_id: StringName = &""
var rolling_plan_steps: Array = []
var rolling_plan_step_runtime_ids: Array[int] = []
var commitments: Array = []
var commitment_runtime_ids: Array[int] = []
var foreground_job_runtime_id: int = 0
var jobs: Array = []
var last_job_scheduler_explanation: Dictionary = {}
var issues: Array = []
var selected_issue_runtime_id: int = 0
var last_selected_issue_runtime_id: int = 0
var last_planned_issue_revision: int = 0
var last_planning_depth: StringName = &"continue_existing"
var last_planning_month_index: int = -1
var decision_state_version: int = 0
var last_decision_explanation: Dictionary = {}
var replanning_pressure: int = 0
var organization_task_commitments: Array = []
var organization_task_commitment_runtime_ids: Array[int] = []


func _init() -> void:
	personality = PERSONALITY_SCRIPT.new()
	cognition = COGNITION_SCRIPT.new()


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	errors.append_array(personality.validate(context))
	errors.append_array(cognition.validate(context))
	if life_axis_definition_id.is_empty():
		errors.append("%s必须有一条人生主轴。" % context)
	if life_axis_started_sim_tick < 0 or next_life_review_year_index < 1:
		errors.append("%s人生主轴时刻或下次审视年份非法。" % context)
	if next_life_review_month_sequence < 1 or next_life_review_month_sequence > 13:
		errors.append("%s下次人生审视月序必须在1—13之间。" % context)
	if long_term_goals.size() > MAX_LONG_TERM_GOALS:
		errors.append("%s长期目标不得超过%d个。" % [context, MAX_LONG_TERM_GOALS])
	if secondary_active_goal_runtime_ids.size() > MAX_SECONDARY_ACTIVE_GOALS:
		errors.append("%s次要活跃目标不得超过%d个。" % [context, MAX_SECONDARY_ACTIVE_GOALS])
	var goal_ids: Dictionary = {}
	var primary_count := 0
	var secondary_count := 0
	for index: int in range(long_term_goals.size()):
		var goal: Variant = long_term_goals[index]
		errors.append_array(goal.validate("%s长期目标[%d]" % [context, index]))
		if goal_ids.has(goal.runtime_id):
			errors.append("%s长期目标运行ID重复：%d。" % [context, goal.runtime_id])
		goal_ids[goal.runtime_id] = true
		if goal.status == &"primary_active":
			primary_count += 1
		if goal.status == &"secondary_active":
			secondary_count += 1
	if primary_count > 1 or secondary_count > MAX_SECONDARY_ACTIVE_GOALS:
		errors.append("%s活跃长期目标数量超过容量。" % context)
	if primary_active_goal_runtime_id > 0 and not goal_ids.has(primary_active_goal_runtime_id):
		errors.append("%s主要活跃目标引用不存在。" % context)
	for runtime_id: int in secondary_active_goal_runtime_ids:
		if not goal_ids.has(runtime_id):
			errors.append("%s次要活跃目标引用不存在：%d。" % [context, runtime_id])
	var bottleneck_ids: Dictionary = {}
	for index: int in range(bottlenecks.size()):
		var bottleneck: Variant = bottlenecks[index]
		errors.append_array(bottleneck.validate("%s瓶颈[%d]" % [context, index]))
		if bottleneck_ids.has(bottleneck.runtime_id):
			errors.append("%s瓶颈运行ID重复：%d。" % [context, bottleneck.runtime_id])
		bottleneck_ids[bottleneck.runtime_id] = true
	if current_bottleneck_runtime_id > 0 and not bottleneck_ids.has(current_bottleneck_runtime_id):
		errors.append("%s当前瓶颈引用不存在。" % context)
	var strategy_ids: Dictionary = {}
	for index: int in range(strategies.size()):
		var strategy: Variant = strategies[index]
		errors.append_array(strategy.validate("%s策略[%d]" % [context, index]))
		if strategy_ids.has(strategy.runtime_id):
			errors.append("%s策略运行ID重复：%d。" % [context, strategy.runtime_id])
		strategy_ids[strategy.runtime_id] = true
		if not bottleneck_ids.has(strategy.bottleneck_runtime_id):
			errors.append("%s策略引用不存在的瓶颈：%d。" % [context, strategy.bottleneck_runtime_id])
	if current_strategy_runtime_id > 0 and not strategy_ids.has(current_strategy_runtime_id):
		errors.append("%s当前策略引用不存在。" % context)
	var step_ids: Dictionary = {}
	for index: int in range(rolling_plan_steps.size()):
		var step: Variant = rolling_plan_steps[index]
		errors.append_array(step.validate("%s计划步骤[%d]" % [context, index]))
		if step_ids.has(step.runtime_id):
			errors.append("%s计划步骤运行ID重复：%d。" % [context, step.runtime_id])
		step_ids[step.runtime_id] = true
		if not strategy_ids.has(step.strategy_runtime_id):
			errors.append("%s计划步骤引用不存在的策略：%d。" % [context, step.strategy_runtime_id])
	var active_reservation_keys: Dictionary = {}
	for index: int in range(commitments.size()):
		var commitment: Variant = commitments[index]
		errors.append_array(commitment.validate("%s承诺[%d]" % [context, index]))
		if not strategy_ids.has(commitment.strategy_runtime_id) or not step_ids.has(commitment.plan_step_runtime_id):
			errors.append("%s承诺引用不存在的策略或步骤。" % context)
		if commitment.status == &"active":
			if active_reservation_keys.has(commitment.reservation_key):
				errors.append("%s活跃预留键重复：%s。" % [context, commitment.reservation_key])
			active_reservation_keys[commitment.reservation_key] = true
	if rolling_plan_step_runtime_ids != _runtime_ids(rolling_plan_steps):
		errors.append("%s计划步骤运行ID索引与对象不一致。" % context)
	if commitment_runtime_ids != _runtime_ids(commitments):
		errors.append("%s承诺运行ID索引与对象不一致。" % context)
	var job_ids: Dictionary = {}
	var running_job_count := 0
	for index: int in range(jobs.size()):
		var job: Variant = jobs[index]
		errors.append_array(job.validate("%s Job[%d]" % [context, index]))
		if job_ids.has(job.runtime_id):
			errors.append("%s Job 运行ID重复：%d。" % [context, job.runtime_id])
		job_ids[job.runtime_id] = true
		if job.job_type not in CharacterJobState.GROWTH_JOB_TYPES and job.job_type != &"organization_management" and job.job_type not in CharacterJobState.PERCEPTION_JOB_TYPES and job.job_type not in CharacterJobState.OPPORTUNISTIC_JOB_TYPES and job.source_organization_task_runtime_id <= 0 and (not strategy_ids.has(job.source_strategy_runtime_id) or not step_ids.has(job.source_plan_step_runtime_id)):
			errors.append("%s Job 引用了不存在的策略或步骤。" % context)
		if job.status == &"running":
			running_job_count += 1
	if running_job_count > 1:
		errors.append("%s同时运行的前台 Job 不得超过一个。" % context)
	if foreground_job_runtime_id > 0 and not job_ids.has(foreground_job_runtime_id):
		errors.append("%s前台 Job 引用不存在。" % context)
	var issue_ids: Dictionary = {}
	var active_merge_keys: Dictionary = {}
	for index: int in range(issues.size()):
		var issue: Variant = issues[index]
		errors.append_array(issue.validate("%s议题[%d]" % [context, index]))
		if issue_ids.has(issue.runtime_id):
			errors.append("%s议题运行ID重复：%d。" % [context, issue.runtime_id])
		issue_ids[issue.runtime_id] = true
		if issue.is_active():
			if active_merge_keys.has(issue.merge_key):
				errors.append("%s活跃议题合并键重复：%s。" % [context, issue.merge_key])
			active_merge_keys[issue.merge_key] = true
	if selected_issue_runtime_id > 0 and not issue_ids.has(selected_issue_runtime_id):
		errors.append("%s当前选中议题引用不存在。" % context)
	if last_selected_issue_runtime_id > 0 and not issue_ids.has(last_selected_issue_runtime_id):
		errors.append("%s上次选中议题引用不存在。" % context)
	if not [&"continue_existing", &"local_repair", &"deep_replan"].has(last_planning_depth):
		errors.append("%s上次规划深度非法。" % context)
	if last_planned_issue_revision < 0 or last_planning_month_index < -1 or decision_state_version < 0:
		errors.append("%s规划修订号、月份或状态版本非法。" % context)
	var relationship_targets: Dictionary = {}
	for index: int in range(relationships.size()):
		var relationship: Variant = relationships[index]
		errors.append_array(relationship.validate("%s关系[%d]" % [context, index]))
		var target_key := "%s:%d" % [relationship.target_kind, relationship.target_runtime_id]
		if relationship_targets.has(target_key):
			errors.append("%s同一方向关系目标重复：%s。" % [context, target_key])
		relationship_targets[target_key] = true
	if replanning_pressure < 0:
		errors.append("%s重规划压力不得为负。" % context)
	var task_commitment_ids: Dictionary = {}
	for task_commitment: Variant in organization_task_commitments:
		errors.append_array(task_commitment.validate("%s宗门任务承诺" % context))
		if task_commitment_ids.has(task_commitment.runtime_id):
			errors.append("%s宗门任务承诺运行ID重复。" % context)
		task_commitment_ids[task_commitment.runtime_id] = true
	if organization_task_commitment_runtime_ids != _runtime_ids(organization_task_commitments):
		errors.append("%s宗门任务承诺运行ID索引与对象不一致。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	var relationship_data: Array[Dictionary] = []
	for relationship: Variant in relationships:
		relationship_data.append(relationship.to_canonical_dict())
	relationship_data.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return int(left["runtime_id"]) < int(right["runtime_id"])
	)
	var goal_data: Array[Dictionary] = []
	for goal: Variant in long_term_goals:
		goal_data.append(goal.to_canonical_dict())
	goal_data.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return int(left["runtime_id"]) < int(right["runtime_id"])
	)
	var issue_data: Array[Dictionary] = []
	for issue: Variant in issues:
		issue_data.append(issue.to_canonical_dict())
	issue_data.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return int(left["runtime_id"]) < int(right["runtime_id"])
	)
	var bottleneck_data := _canonical_objects(bottlenecks)
	var strategy_data := _canonical_objects(strategies)
	var plan_step_data := _canonical_objects(rolling_plan_steps)
	var commitment_data := _canonical_objects(commitments)
	var job_data := _canonical_objects(jobs)
	var organization_task_commitment_data := _canonical_objects(organization_task_commitments)
	return {
		"bottlenecks": bottleneck_data,
		"cognition": cognition.to_canonical_dict(),
		"commitment_runtime_ids": _sorted_copy(commitment_runtime_ids),
		"commitments": commitment_data,
		"current_bottleneck_runtime_id": current_bottleneck_runtime_id,
		"current_bottleneck_definition_id": String(current_bottleneck_definition_id),
		"current_strategy_definition_id": String(current_strategy_definition_id),
		"current_strategy_runtime_id": current_strategy_runtime_id,
		"foreground_job_runtime_id": foreground_job_runtime_id,
		"issues": issue_data,
		"jobs": job_data,
		"last_job_scheduler_explanation": last_job_scheduler_explanation.duplicate(true),
		"selected_issue_runtime_id": selected_issue_runtime_id,
		"last_selected_issue_runtime_id": last_selected_issue_runtime_id,
		"last_planned_issue_revision": last_planned_issue_revision,
		"last_planning_depth": String(last_planning_depth),
		"last_planning_month_index": last_planning_month_index,
		"decision_state_version": decision_state_version,
		"last_decision_explanation": last_decision_explanation.duplicate(true),
		"life_axis_definition_id": String(life_axis_definition_id),
		"life_axis_started_sim_tick": life_axis_started_sim_tick,
		"long_term_goals": goal_data,
		"next_life_review_month_sequence": next_life_review_month_sequence,
		"next_life_review_year_index": next_life_review_year_index,
		"organization_task_commitment_runtime_ids": _sorted_copy(organization_task_commitment_runtime_ids),
		"organization_task_commitments": organization_task_commitment_data,
		"personality": personality.to_canonical_dict(),
		"primary_active_goal_runtime_id": primary_active_goal_runtime_id,
		"relationships": relationship_data,
		"replanning_pressure": replanning_pressure,
		"rolling_plan_steps": plan_step_data,
		"rolling_plan_step_runtime_ids": _sorted_copy(rolling_plan_step_runtime_ids),
		"secondary_active_goal_runtime_ids": _sorted_copy(secondary_active_goal_runtime_ids),
		"strategies": strategy_data,
		"temporary_goal_runtime_ids": _sorted_copy(temporary_goal_runtime_ids),
	}


func _sorted_copy(values: Array[int]) -> Array[int]:
	var result: Array[int] = values.duplicate()
	result.sort()
	return result


func _runtime_ids(objects: Array) -> Array[int]:
	var result: Array[int] = []
	for object: Variant in objects:
		result.append(object.runtime_id)
	result.sort()
	return result


func _canonical_objects(objects: Array) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for object: Variant in objects:
		result.append(object.to_canonical_dict())
	result.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return int(left["runtime_id"]) < int(right["runtime_id"])
	)
	return result
