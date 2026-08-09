class_name RollingPlanBuilder
extends RefCounted

const BOTTLENECK_SCRIPT := preload("res://src/sim/state/characters/character_bottleneck_state.gd")
const STRATEGY_SCRIPT := preload("res://src/sim/state/characters/character_strategy_state.gd")
const PLAN_STEP_SCRIPT := preload("res://src/sim/state/characters/character_plan_step_state.gd")
const COMMITMENT_SCRIPT := preload("res://src/sim/state/characters/character_commitment_state.gd")


func build(
	world_state: WorldState,
	character: Variant,
	selected_issue: Variant,
	selected_candidate: Dictionary,
	period_start_sim_tick: int,
	period_end_sim_tick: int
) -> Dictionary:
	var decision: Variant = character.decision_state
	var created_ids: Array[int] = []
	var bottleneck: Variant = _get_or_create_bottleneck(world_state, decision, selected_issue, selected_candidate, created_ids)
	var strategy: Variant = _get_or_create_strategy(world_state, decision, selected_issue, selected_candidate, bottleneck, created_ids)
	var step: Variant = _get_or_create_step(world_state, decision, selected_candidate, strategy, created_ids)
	var commitment: Variant = _get_or_create_commitment(
		world_state, decision, strategy, step, period_start_sim_tick, period_end_sim_tick, created_ids
	)
	decision.current_bottleneck_runtime_id = bottleneck.runtime_id
	decision.current_bottleneck_definition_id = bottleneck.definition_id
	decision.current_strategy_runtime_id = strategy.runtime_id
	decision.current_strategy_definition_id = strategy.definition_id
	decision.rolling_plan_step_runtime_ids = _runtime_ids(decision.rolling_plan_steps)
	decision.commitment_runtime_ids = _runtime_ids(decision.commitments)
	decision.decision_state_version += 1
	return {
		"bottleneck_runtime_id": bottleneck.runtime_id,
		"commitment_runtime_id": commitment.runtime_id,
		"created_runtime_ids": created_ids,
		"plan_step_runtime_id": step.runtime_id,
		"strategy_runtime_id": strategy.runtime_id,
	}


func _get_or_create_bottleneck(
	world_state: WorldState, decision: Variant, issue: Variant, candidate: Dictionary, created_ids: Array[int]
) -> Variant:
	var definition_id := StringName(candidate["bottleneck_id"])
	for existing: Variant in decision.bottlenecks:
		if existing.status == &"active" and existing.definition_id == definition_id and existing.related_goal_runtime_id == int(candidate["related_goal_runtime_id"]):
			existing.last_confirmed_sim_tick = world_state.absolute_sim_tick
			return existing
	for existing: Variant in decision.bottlenecks:
		if existing.status == &"active":
			existing.status = &"resolved"
	var bottleneck := BOTTLENECK_SCRIPT.new()
	bottleneck.runtime_id = world_state.allocate_runtime_id()
	bottleneck.definition_id = definition_id
	bottleneck.source_issue_runtime_id = issue.runtime_id
	bottleneck.related_goal_runtime_id = int(candidate["related_goal_runtime_id"])
	bottleneck.first_identified_sim_tick = world_state.absolute_sim_tick
	bottleneck.last_confirmed_sim_tick = world_state.absolute_sim_tick
	decision.bottlenecks.append(bottleneck)
	created_ids.append(bottleneck.runtime_id)
	return bottleneck


func _get_or_create_strategy(
	world_state: WorldState, decision: Variant, issue: Variant, candidate: Dictionary, bottleneck: Variant, created_ids: Array[int]
) -> Variant:
	var definition_id := StringName(candidate["strategy_id"])
	for existing: Variant in decision.strategies:
		if existing.status == &"active" and existing.definition_id == definition_id and existing.bottleneck_runtime_id == bottleneck.runtime_id:
			existing.selected_score = int(candidate["score"])
			existing.continuity_bonus = int(candidate["continuity_bonus"])
			return existing
	for existing: Variant in decision.strategies:
		if existing.status == &"active":
			existing.status = &"replaced"
	var strategy := STRATEGY_SCRIPT.new()
	strategy.runtime_id = world_state.allocate_runtime_id()
	strategy.definition_id = definition_id
	strategy.bottleneck_runtime_id = bottleneck.runtime_id
	strategy.source_issue_runtime_id = issue.runtime_id
	strategy.related_goal_runtime_id = int(candidate["related_goal_runtime_id"])
	strategy.selected_score = int(candidate["score"])
	strategy.continuity_bonus = int(candidate["continuity_bonus"])
	strategy.selected_sim_tick = world_state.absolute_sim_tick
	decision.strategies.append(strategy)
	created_ids.append(strategy.runtime_id)
	return strategy


func _get_or_create_step(
	world_state: WorldState, decision: Variant, candidate: Dictionary, strategy: Variant, created_ids: Array[int]
) -> Variant:
	var step_kind := StringName(candidate["plan_step_kind"])
	# 复用集合刻意不含 blocked：失败过的步骤直接还给调用方，它的状态仍是 blocked，
	# 派工只认 ready，于是重规划表面成功、实际永远派不出工。让它走下面的新建分支，
	# 由 cancel + 新建换来一个真正可执行的步骤。
	for existing: Variant in decision.rolling_plan_steps:
		if existing.strategy_runtime_id == strategy.runtime_id and existing.step_kind == step_kind and existing.status in [&"planned", &"ready", &"in_progress"]:
			return existing
	for existing: Variant in decision.rolling_plan_steps:
		if existing.status in [&"planned", &"ready", &"in_progress", &"blocked"]:
			existing.status = &"cancelled"
	var step := PLAN_STEP_SCRIPT.new()
	step.runtime_id = world_state.allocate_runtime_id()
	step.strategy_runtime_id = strategy.runtime_id
	step.step_kind = step_kind
	step.desired_outcome_code = StringName("advance_%s" % candidate["bottleneck_id"])
	step.status = &"ready"
	step.created_sim_tick = world_state.absolute_sim_tick
	decision.rolling_plan_steps.append(step)
	created_ids.append(step.runtime_id)
	return step


func _get_or_create_commitment(
	world_state: WorldState,
	decision: Variant,
	strategy: Variant,
	step: Variant,
	period_start_sim_tick: int,
	period_end_sim_tick: int,
	created_ids: Array[int]
) -> Variant:
	for existing: Variant in decision.commitments:
		if existing.status == &"active" and existing.strategy_runtime_id == strategy.runtime_id and existing.plan_step_runtime_id == step.runtime_id:
			existing.period_start_sim_tick = period_start_sim_tick
			existing.period_end_sim_tick = period_end_sim_tick
			existing.reserved_amount = maxi(0, period_end_sim_tick - period_start_sim_tick)
			existing.revision += 1
			return existing
	for existing: Variant in decision.commitments:
		if existing.status == &"active" and existing.reservation_key == &"foreground_time":
			existing.status = &"released"
	var commitment := COMMITMENT_SCRIPT.new()
	commitment.runtime_id = world_state.allocate_runtime_id()
	commitment.strategy_runtime_id = strategy.runtime_id
	commitment.plan_step_runtime_id = step.runtime_id
	commitment.period_start_sim_tick = period_start_sim_tick
	commitment.period_end_sim_tick = period_end_sim_tick
	commitment.reserved_amount = maxi(0, period_end_sim_tick - period_start_sim_tick)
	decision.commitments.append(commitment)
	created_ids.append(commitment.runtime_id)
	return commitment


func _runtime_ids(objects: Array) -> Array[int]:
	var result: Array[int] = []
	for object: Variant in objects:
		result.append(object.runtime_id)
	result.sort()
	return result
