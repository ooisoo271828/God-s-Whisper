extends RefCounted

## 6B.7 存档/哈希：亚格坐标存读档一致；旧 schema 存档被明确拒绝。
const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const SAVE_SERVICE_SCRIPT := preload("res://src/sim/persistence/world_save_service.gd")

func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		return ["6B.7 配置加载失败：%s" % " | ".join(config_result.errors)]
	var catalog: ConfigCatalog = config_result.catalog
	var world := WorldState.new()
	world.initialize(271828, catalog.data_version, catalog.manifest_hash)
	var berr: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not berr.is_empty():
		return ["6B.7 建局失败：%s" % " | ".join(berr)]

	# 选取一个亚格坐标非零的人物
	var sample_char: Variant = null
	var sx: int = 0
	var sy: int = 0
	for cid: int in world.characters.get_runtime_ids():
		var c: Variant = world.characters.get_character(cid)
		if c.subgrid_x != 0 or c.subgrid_y != 0:
			sample_char = c
			sx = c.subgrid_x
			sy = c.subgrid_y
			break
	if sample_char == null:
		failures.append("建局后至少应有一个人物亚格坐标非零（亚格锚定生效）。")
		return failures

	var service := SAVE_SERVICE_SCRIPT.new()
	var envelope: Dictionary = service.create_envelope(world, catalog)
	var restored_result: Dictionary = service.restore_from_envelope(envelope, catalog)
	_check(failures, restored_result["errors"].is_empty(), "v5 存档应能正常读回：%s" % str(restored_result["errors"]))
	var restored_world: Variant = restored_result["world_state"]
	if restored_world != null:
		var rc: Variant = restored_world.characters.get_character_by_definition_id(sample_char.definition_id)
		_check(failures, rc != null, "读档后样本人物应存在。")
		if rc != null:
			_check(failures, rc.subgrid_x == sx and rc.subgrid_y == sy,
				"读档后人物亚格坐标应保持一致（实际=%d,%d 期望=%d,%d）。" % [rc.subgrid_x, rc.subgrid_y, sx, sy])

	# 旧 schema 存档必须被明确拒绝（6A 决策：禁止静默误读旧档）
	var old_env: Dictionary = envelope.duplicate(true)
	old_env["save_schema_version"] = 4
	old_env["state_hash_schema_version"] = "state-hash-v12"
	var old_result: Dictionary = service.restore_from_envelope(old_env, catalog)
	_check(failures, not old_result["errors"].is_empty() and old_result["world_state"] == null,
		"schema=4 / hash=v12 的旧存档必须被拒绝。")
	return failures


func _check(failures: Array[String], cond: bool, msg: String) -> void:
	if not cond:
		failures.append("6B.7 存档: " + msg)
