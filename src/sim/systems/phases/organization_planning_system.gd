class_name OrganizationPlanningSystem
extends RefCounted

const AUTHORITY_SCRIPT := preload("res://src/sim/organizations/organization_authority_service.gd")
const AFFAIR_SCRIPT := preload("res://src/sim/organizations/organization_affair_service.gd")
const DECISION_SCRIPT := preload("res://src/sim/organizations/organization_decision_service.gd")
const TASK_SCRIPT := preload("res://src/sim/organizations/organization_task_service.gd")
const TERRITORY_ECONOMY_SCRIPT := preload("res://src/sim/economy/territory_economy_service.gd")
const TERRITORY_EXPANSION_SCRIPT := preload("res://src/sim/organizations/territory_expansion_service.gd")
const WAGE_SCRIPT := preload("res://src/sim/economy/wage_settlement_service.gd")
const SHOP_SCRIPT := preload("res://src/sim/economy/organization_shop_service.gd")
const RECRUITMENT_SCRIPT := preload("res://src/sim/characters/population_recruitment_service.gd")
const LIFECYCLE_SCRIPT := preload("res://src/sim/organizations/organization_lifecycle_service.gd")
const TERRITORY_WAR_SCRIPT := preload("res://src/sim/organizations/territory_war_service.gd")

var _authority: RefCounted
var _affairs: RefCounted
var _decisions: RefCounted
var _tasks: RefCounted
var _territory_economy: RefCounted
var _territory_expansion: RefCounted
var _recruitment: RefCounted
var _lifecycle: RefCounted
var _territory_war: RefCounted
var _wage: RefCounted
var _shop: RefCounted
var _calendar_service: CalendarService
var _event_specs: Array[Dictionary] = []


func _init(catalog: ConfigCatalog, calendar: CalendarService = null) -> void:
	_authority = AUTHORITY_SCRIPT.new(catalog)
	_affairs = AFFAIR_SCRIPT.new(catalog)
	_decisions = DECISION_SCRIPT.new(catalog)
	_tasks = TASK_SCRIPT.new(catalog)
	_territory_economy = TERRITORY_ECONOMY_SCRIPT.new(catalog)
	_territory_expansion = TERRITORY_EXPANSION_SCRIPT.new(catalog)
	if calendar == null:
		calendar = CalendarService.new()
		calendar.load_default_tables()
	_calendar_service = calendar
	_recruitment = RECRUITMENT_SCRIPT.new(catalog, calendar)
	_lifecycle = LIFECYCLE_SCRIPT.new(catalog)
	_territory_war = TERRITORY_WAR_SCRIPT.new()
	_wage = WAGE_SCRIPT.new(catalog)
	_shop = SHOP_SCRIPT.new(catalog)


func execute(world_state: WorldState) -> Array[String]:
	_event_specs.clear()
	var errors: Array[String] = []
	errors.append_array(_authority.get_errors())
	errors.append_array(_affairs.get_errors())
	errors.append_array(_decisions.get_errors())
	errors.append_array(_tasks.get_errors())
	errors.append_array(_territory_economy.get_errors())
	errors.append_array(_territory_expansion.get_errors())
	errors.append_array(_recruitment.get_errors())
	errors.append_array(_wage.get_errors())
	errors.append_array(_shop.get_errors())
	if not errors.is_empty():
		return errors
	var recruitment_result: Dictionary = _recruitment.settle_due_batches(world_state)
	errors.append_array(recruitment_result.get("errors", []))
	_event_specs.append_array(recruitment_result.get("event_specs", []))
	var economy_result: Dictionary = _territory_economy.settle_upcoming_month(world_state)
	errors.append_array(economy_result.get("errors", []))
	_event_specs.append_array(economy_result.get("event_specs", []))
	for organization_runtime_id: int in world_state.organizations.get_runtime_ids():
		var organization: Variant = world_state.organizations.get_organization(organization_runtime_id)
		var reports: Array[RefCounted] = _authority.get_readable_reports(
			organization,
			organization.manager_character_runtime_id,
			world_state.absolute_sim_tick
		)
		var result: Dictionary = _affairs.review_and_upsert(world_state, organization, reports)
		errors.append_array(result.get("errors", []))
		for issue_runtime_id: int in result.get("created_issue_ids", []):
			_event_specs.append({
				"actor_ids": [organization.manager_character_runtime_id],
				"event_type": "organization_issue_created",
				"payload": {
					"issue_runtime_id": issue_runtime_id,
					"month_index": world_state.flow_state.month_index,
					"organization_runtime_id": organization.runtime_id,
				},
				"priority": 42,
				"result_code": "organization_issue_registered",
				"target_ids": [organization.runtime_id, issue_runtime_id],
			})
		var decision_result: Dictionary = _decisions.process_organization(world_state, organization)
		errors.append_array(decision_result.get("errors", []))
		for decision_runtime_id: int in decision_result.get("drafted_decision_ids", []):
			_event_specs.append({
				"actor_ids": [organization.manager_character_runtime_id],
				"event_type": "organization_decision_drafted",
				"payload": {
					"decision_runtime_id": decision_runtime_id,
					"month_index": world_state.flow_state.month_index,
					"organization_runtime_id": organization.runtime_id,
				},
				"priority": 43,
				"result_code": "organization_decision_awaiting_management_job",
				"target_ids": [organization.runtime_id, decision_runtime_id],
			})
		var task_result: Dictionary = _tasks.process_organization(world_state, organization)
		errors.append_array(task_result.get("errors", []))
		for task_runtime_id: int in task_result.get("published_task_ids", []):
			var delivered_character_runtime_ids: Array = task_result.get("delivery_character_ids_by_task", {}).get(str(task_runtime_id), [])
			_event_specs.append({
				"actor_ids": [organization.manager_character_runtime_id],
				"event_type": "organization_task_published",
				"payload": {
					"delivered_character_runtime_ids": delivered_character_runtime_ids.duplicate(),
					"month_index": world_state.flow_state.month_index,
					"organization_runtime_id": organization.runtime_id,
					"task_runtime_id": task_runtime_id,
				},
				"priority": 44,
				"result_code": "organization_task_published_and_delivered",
				"target_ids": [organization.runtime_id, task_runtime_id],
			})
		# S3 无战圈地清除（2026-08-14 裁决）：获得新领地必须经历领地战争。
		# territory_expansion 的"立阵秒占"路径整体禁用——无主格扩张改走宣战打守卫
		# （territory_war_service 的 _pick_war_target 已覆盖无主格，宣战胜后经 organization_territory_gained 归属）。
		# var territory_result: Dictionary = _territory_expansion.process_organization(world_state, organization)
		# errors.append_array(territory_result.get("errors", []))
		# _event_specs.append_array(territory_result.get("event_specs", []))
		var shop_result: Dictionary = _shop.process_organization_month(world_state, organization)
		errors.append_array(shop_result.get("errors", []))
		_event_specs.append_array(shop_result.get("event_specs", []))
	var lifecycle_result: Dictionary = _lifecycle.process_month(world_state)
	errors.append_array(lifecycle_result.get("errors", []))
	_event_specs.append_array(lifecycle_result.get("event_specs", []))
	# 1.9 领地争夺战：每月先结算现战、再按管理层自愿低概率发起新战（事件流可供 rumor 散播）。
	var war_events: Array = _territory_war.process_month(world_state)
	_event_specs.append_array(war_events)
	var month_info := _calendar_service.get_current_month_info(world_state.absolute_sim_tick)
	if month_info.has("month_sequence") and int(month_info["month_sequence"]) % 3 == 0:
		var wage_result: Dictionary = _wage.settle_quarter(world_state)
		errors.append_array(wage_result.get("errors", []))
		_event_specs.append_array(wage_result.get("event_specs", []))
	return errors


func drain_domain_event_specs() -> Array[Dictionary]:
	var result := _event_specs.duplicate(true)
	_event_specs.clear()
	return result
