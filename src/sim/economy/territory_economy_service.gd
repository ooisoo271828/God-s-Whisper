class_name TerritoryEconomyService
extends RefCounted

const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const STANDARD_MONTH_TICKS: int = 30 * 1440
const PERCENT_SCALE: int = 100

var _production_by_abundance: Dictionary = {}
var _item_definitions: Dictionary = {}
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	if catalog == null:
		_errors.append("领地经济服务缺少配置目录。")
		return
	for row: Dictionary in catalog.get_csv_rows(&"territory_production"):
		_production_by_abundance[StringName(row["abundance_tier"])] = row
	for row: Dictionary in catalog.get_csv_rows(&"item_definitions"):
		_item_definitions[StringName(row["item_id"])] = row
	for tier: StringName in [&"poor", &"normal", &"rich"]:
		if not _production_by_abundance.has(tier):
			_errors.append("领地产出缺少丰度档：%s。" % tier)


func get_errors() -> Array[String]:
	return _errors.duplicate()


func settle_upcoming_month(world_state: WorldState) -> Dictionary:
	var event_specs: Array[Dictionary] = []
	var errors: Array[String] = []
	if world_state == null or world_state.flow_state.next_month_sim_tick <= world_state.absolute_sim_tick:
		return {"errors": ["领地产出要求已经开始且具有合法月末时刻。"], "event_specs": event_specs}
	var target_tick: int = world_state.flow_state.next_month_sim_tick
	for organization_runtime_id: int in world_state.organizations.get_runtime_ids():
		var organization: Variant = world_state.organizations.get_organization(organization_runtime_id)
		var rice_total := 0
		var qi_total := 0
		var created_item_ids: Array[int] = []
		var territory_ids: Array[int] = organization.territory_cell_runtime_ids.duplicate()
		territory_ids.sort()
		for cell_runtime_id: int in territory_ids:
			var cell: Variant = world_state.map_state.get_cell(cell_runtime_id)
			if cell == null or cell.owner_organization_runtime_id != organization.runtime_id:
				errors.append("宗门%d领地产出引用非法格子%d。" % [organization.runtime_id, cell_runtime_id])
				continue
			var result := _settle_cell(world_state, organization, cell, target_tick)
			errors.append_array(result.get("errors", []))
			rice_total += int(result.get("immortal_rice_units", 0))
			qi_total += int(result.get("immortal_qi_units", 0))
			created_item_ids.append_array(result.get("created_item_runtime_ids", []))
		if rice_total > 0 or qi_total > 0 or not created_item_ids.is_empty():
			organization.resources["immortal_rice_units"] = int(organization.resources.get("immortal_rice_units", 0)) + rice_total
			organization.resources["immortal_qi_units"] = int(organization.resources.get("immortal_qi_units", 0)) + qi_total
			event_specs.append({
				"actor_ids": [organization.manager_character_runtime_id],
				"event_type": &"territory_production_settled",
				"payload": {
					"created_item_runtime_ids": created_item_ids,
					"immortal_qi_units": qi_total,
					"immortal_rice_units": rice_total,
					"organization_runtime_id": organization.runtime_id,
					"settled_to_sim_tick": target_tick,
				},
				"priority": 41,
				"result_code": &"territory_resources_produced",
				"target_ids": [organization.runtime_id] + created_item_ids,
			})
	return {"errors": errors, "event_specs": event_specs}


func _settle_cell(world_state: WorldState, organization: Variant, cell: Variant, target_tick: int) -> Dictionary:
	var definition: Dictionary = _production_by_abundance.get(cell.abundance, {})
	if definition.is_empty() or cell.storage_location_runtime_id <= 0:
		return {"errors": ["领地格%d缺少产出定义或本地仓储。" % cell.runtime_id]}
	var from_tick: int = maxi(cell.production_last_settled_sim_tick, world_state.absolute_sim_tick)
	var delta_ticks: int = target_tick - from_tick
	if delta_ticks <= 0:
		return {"errors": [] as Array[String], "immortal_rice_units": 0, "immortal_qi_units": 0, "created_item_runtime_ids": [] as Array[int]}
	var loss_percent := _distance_loss_percent(world_state, organization, cell, definition)
	var effective_percent := PERCENT_SCALE - loss_percent
	var rice_numerator: int = int(definition["immortal_rice_per_standard_month"]) * delta_ticks * effective_percent + cell.immortal_rice_remainder
	var qi_numerator: int = int(definition["immortal_qi_per_standard_month"]) * delta_ticks * effective_percent + cell.immortal_qi_remainder
	var denominator := STANDARD_MONTH_TICKS * PERCENT_SCALE
	var rice_units: int = int(rice_numerator / denominator)
	var qi_units: int = int(qi_numerator / denominator)
	cell.immortal_rice_remainder = rice_numerator % denominator
	cell.immortal_qi_remainder = qi_numerator % denominator
	cell.production_last_settled_sim_tick = target_tick
	cell.item_production_progress_ticks += int(delta_ticks * effective_percent / PERCENT_SCALE)
	var interval_ticks := int(definition["item_interval_standard_months"]) * STANDARD_MONTH_TICKS
	var created_item_ids: Array[int] = []
	while cell.item_production_progress_ticks >= interval_ticks:
		cell.item_production_progress_ticks -= interval_ticks
		var item_runtime_id := _create_or_merge_item(world_state, organization.runtime_id, cell.storage_location_runtime_id, StringName(definition["item_definition_id"]), int(definition["item_quantity"]))
		if item_runtime_id <= 0:
			return {"errors": ["领地格%d具体物品产出失败。" % cell.runtime_id]}
		created_item_ids.append(item_runtime_id)
	return {
		"created_item_runtime_ids": created_item_ids,
		"errors": [] as Array[String],
		"immortal_qi_units": qi_units,
		"immortal_rice_units": rice_units,
	}


func _distance_loss_percent(world_state: WorldState, organization: Variant, cell: Variant, definition: Dictionary) -> int:
	var base_location: Variant = world_state.map_state.get_location(organization.base_location_runtime_id)
	var base_cell: Variant = null if base_location == null else world_state.map_state.get_cell(base_location.cell_runtime_id)
	if base_cell == null:
		return 0
	var distance := absi(cell.x - base_cell.x) + absi(cell.y - base_cell.y)
	var extra_distance := maxi(0, distance - 1)
	return mini(int(definition["max_distance_loss_percent"]), extra_distance * int(definition["distance_loss_percent_per_cell"]))


func _create_or_merge_item(world_state: WorldState, organization_runtime_id: int, location_runtime_id: int, definition_id: StringName, quantity: int) -> int:
	var definition: Dictionary = _item_definitions.get(definition_id, {})
	if definition.is_empty():
		return 0
	if bool(definition["is_stackable"]):
		for existing: Variant in world_state.items.get_items_at_location(location_runtime_id):
			if existing.definition_id == definition_id and existing.claimant_kind == &"organization" and existing.claimant_runtime_id == organization_runtime_id and existing.reserved_trade_runtime_id == 0 and existing.reserved_job_runtime_id == 0 and existing.quantity + quantity <= existing.max_stack:
				existing.quantity += quantity
				return existing.runtime_id
	var item := ITEM_SCRIPT.new()
	item.runtime_id = world_state.allocate_runtime_id()
	item.definition_id = definition_id
	item.quantity = quantity
	item.location_runtime_id = location_runtime_id
	item.claimant_kind = &"organization"
	item.claimant_runtime_id = organization_runtime_id
	item.is_stackable = bool(definition["is_stackable"])
	item.max_stack = int(definition["max_stack"])
	item.container_capacity = int(definition["container_capacity"])
	item.created_sim_tick = world_state.absolute_sim_tick
	return item.runtime_id if world_state.items.add(item) else 0
