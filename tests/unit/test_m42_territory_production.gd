extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const ECONOMY_SCRIPT := preload("res://src/sim/economy/territory_economy_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		return ["M4.2配置加载失败。"]
	var catalog: ConfigCatalog = config_result.catalog
	var world := WorldState.new()
	world.initialize(4202, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not errors.is_empty():
		return ["M4.2建局失败：%s" % " | ".join(errors)]
	world.flow_state.next_month_sim_tick = 30 * 1440
	var before_rice := 0
	for organization_id: int in world.organizations.get_runtime_ids():
		before_rice += int(world.organizations.get_organization(organization_id).resources.get("immortal_rice_units", 0))
	var economy: RefCounted = ECONOMY_SCRIPT.new(catalog)
	var first: Dictionary = economy.settle_upcoming_month(world)
	_expect_true(failures, first.get("errors", []).is_empty(), "M4.2首次月度领地产出不得报错。")
	_expect_equal(failures, first.get("event_specs", []).size(), 4, "四个宗门应各形成一条聚合产出事件。")
	var after_rice := 0
	for organization_id: int in world.organizations.get_runtime_ids():
		after_rice += int(world.organizations.get_organization(organization_id).resources.get("immortal_rice_units", 0))
	_expect_true(failures, after_rice > before_rice, "领地必须产生真实仙稻资源。")
	var first_organization: Variant = world.organizations.get_organization(world.organizations.get_runtime_ids()[0])
	var first_cell: Variant = world.map_state.get_cell(first_organization.territory_cell_runtime_ids[0])
	_expect_equal(failures, first_cell.production_last_settled_sim_tick, 30 * 1440, "格子必须记录结算水位。")
	var second: Dictionary = economy.settle_upcoming_month(world)
	var repeated_rice := 0
	for organization_id: int in world.organizations.get_runtime_ids():
		repeated_rice += int(world.organizations.get_organization(organization_id).resources.get("immortal_rice_units", 0))
	_expect_true(failures, second.get("errors", []).is_empty(), "重复结算同一水位不应报错。")
	_expect_equal(failures, repeated_rice, after_rice, "同一月份不得重复产出。")
	return failures


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
