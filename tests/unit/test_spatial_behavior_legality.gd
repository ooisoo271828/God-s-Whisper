extends RefCounted

## 6B.5 行为合法性专项审计
## 对应方案第 326-342 行：每个行为必须明确使用哪一种空间谓词，
## 禁止用"都在同一宏格"替代真实接触；批次2 功法书接触/研读/突破链在新空间中仍成立。
##
## 审计分四部分：
##   A 静态禁令：行为门禁不得使用宏格（cell）等值比较冒充接触；
##   B 谓词登记：方案点名的每类行为，其门禁语句必须真实存在于所声明的实现处；
##   C 权威前提：地点↔亚格必须一一对应，否则"同地点"不等价于"同亚格"，谓词失去意义；
##   D 关键拒绝路径：异地物品必须不可接触（批次2 功法书链的退出条件）。
const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const SCHEDULER_SCRIPT := preload("res://src/sim/systems/phases/job_scheduler.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")

## A 部分白名单：允许出现宏格等值比较的文件及其正当理由（均非行为门禁）。
const CELL_COMPARE_ALLOWLIST: Dictionary = {
	"res://src/sim/state/characters/character_state_collection.gd": "位置索引簿记与引用一致性校验，非接触判定",
}

## B 部分登记表：行为 -> [实现文件, 必须存在的门禁语句, 使用的空间谓词]
const PREDICATE_REGISTRY: Array = [
	["功法书接触与研读可达", "res://src/sim/systems/phases/job_scheduler.gd",
		"if item.owner_character_runtime_id == character.runtime_id or item.location_runtime_id == character.location_runtime_id:", "同地点(=同亚格)"],
	["规划期物品合法性", "res://src/sim/planning/strategy_legality_filter.gd",
		"if item.owner_character_runtime_id == character.runtime_id or item.location_runtime_id == character.location_runtime_id:", "同地点(=同亚格)"],
	["突破/研读物品可达", "res://src/sim/characters/cultivation_progression_service.gd",
		"if item.owner_character_runtime_id == character.runtime_id or item.location_runtime_id == character.location_runtime_id:", "同地点(=同亚格)"],
	["组织任务领取", "res://src/sim/organizations/organization_task_execution_service.gd",
		"character.location_runtime_id != task.source_location_runtime_id", "同地点(=同亚格)"],
	["组织任务交付", "res://src/sim/organizations/organization_task_execution_service.gd",
		"character.location_runtime_id != task.target_location_runtime_id", "同地点(=同亚格)"],
	["组织任务去程/返程移动", "res://src/sim/organizations/organization_task_execution_service.gd",
		"SGS.travel_workload_minutes(travel_start, travel_goal)", "亚格路径耗时"],
	["计划驱动移动", "res://src/sim/systems/phases/job_scheduler.gd",
		"SGS.travel_workload_minutes(", "亚格路径耗时"],
	["社交/信息会面", "res://src/sim/systems/phases/job_scheduler.gd",
		"get_runtime_ids_at_location(character.location_runtime_id)", "同地点(=同亚格)"],
	# 2026-08-09：挑战改为掉落池模板化后，门禁由"链式 is_empty 判断"改为
	# "以角色当前地点解析挑战模板"，就地语义由下面这行承载（cloc 取自角色当前 location）。
	["野外挑战进入", "res://src/sim/systems/phases/job_scheduler.gd",
		"var cloc: Variant = world_state.map_state.get_location(character.location_runtime_id)", "就地(同地点)"],
	# 2026-08-09 晚：DEC-002 兜底空转链修复把就地资源采集改为正逻辑（站矿即采、不在地点先移动），
	# 旧负逻辑门禁"不在资源点则改打听"已删除，就地语义由正逻辑谓词承载。
	["就地资源采集", "res://src/sim/systems/phases/job_scheduler.gd",
		"location_type == &\"resource_site\" and", "就地(同地点)"],
	["死亡掉落见证", "res://src/sim/characters/character_death_service.gd",
		"observer.location_runtime_id != deceased.location_runtime_id", "同地点(=同亚格)"],
	["资产合并与容器保管", "res://src/sim/economy/asset_transfer_service.gd",
		"item.location_runtime_id == container.location_runtime_id", "同地点(=同亚格)"],
	["战斗接敌/抢夺", "res://src/sim/systems/phases/interaction_resolver.gd",
		"holder.location_runtime_id == attacker.location_runtime_id", "同地点(=同亚格)"],
	["回宗门基地", "res://src/sim/planning/strategy_legality_filter.gd",
		"character.location_runtime_id == organization.base_location_runtime_id", "同地点(=同亚格)"],
]


func run() -> Array[String]:
	var failures: Array[String] = []
	_audit_no_macro_substitution(failures)
	_audit_predicate_registry(failures)
	_audit_runtime(failures)
	return failures


## A：全量扫描 src/sim，禁止行为代码用宏格等值冒充"真实接触"。
func _audit_no_macro_substitution(failures: Array[String]) -> void:
	var scanned := 0
	for path: String in _collect_gd_files("res://src/sim"):
		var text := _read(path)
		if text.is_empty():
			continue
		scanned += 1
		var line_no := 0
		for line: String in text.split("\n"):
			line_no += 1
			# 跳过注释行：解释性注释可能含 cell_runtime_id == 字样，但不构成代码违规。
			if line.strip_edges().begins_with("#"):
				continue
			if not ("cell_runtime_id ==" in line or "cell_runtime_id !=" in line):
				continue
			if CELL_COMPARE_ALLOWLIST.has(path):
				continue
			failures.append("6B.5审计A: %s:%d 使用宏格等值比较，疑似以'同宏格'替代真实接触：%s"
				% [path, line_no, line.strip_edges()])
	if scanned < 20:
		failures.append("6B.5审计A: 扫描到的源文件过少(%d)，静态审计可能未真正生效。" % scanned)
	# 自证：白名单文件必须确实命中该模式，否则说明检测器失效或白名单已过期（审计空转）。
	for allowed_path: String in CELL_COMPARE_ALLOWLIST:
		var allowed_text := _read(allowed_path)
		if not ("cell_runtime_id ==" in allowed_text or "cell_runtime_id !=" in allowed_text):
			failures.append("6B.5审计A: 白名单项 %s 已不含宏格比较，应移除白名单（否则审计形同虚设）。" % allowed_path)


## B：方案点名的每类行为，其门禁语句必须真实存在（防止改名/删除后审计空转）。
func _audit_predicate_registry(failures: Array[String]) -> void:
	for entry: Array in PREDICATE_REGISTRY:
		var behavior: String = entry[0]
		var path: String = entry[1]
		var gate: String = entry[2]
		var predicate: String = entry[3]
		var text := _read(path)
		if text.is_empty():
			failures.append("6B.5审计B: 行为「%s」声明的实现文件不可读：%s" % [behavior, path])
			continue
		if not (gate in text):
			failures.append("6B.5审计B: 行为「%s」应以谓词[%s]在 %s 中把关，但门禁语句已不存在：%s"
				% [behavior, predicate, path, gate])


## C+D：运行时前提与关键拒绝路径。
func _audit_runtime(failures: Array[String]) -> void:
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		failures.append("6B.5审计C: 配置加载失败：%s" % " | ".join(config_result.errors))
		return
	var world := WorldState.new()
	world.initialize(16180, config_result.catalog.data_version, config_result.catalog.manifest_hash)
	var berr: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, config_result.catalog)
	if not berr.is_empty():
		failures.append("6B.5审计C: 建局失败：%s" % " | ".join(berr))
		return

	# C：地点↔亚格一一对应 —— 这是"同地点等价于同亚格"的前提，谓词合法性全靠它。
	var seen_subgrid: Dictionary = {}
	var collisions: Array[String] = []
	var location_count := 0
	for entry: Dictionary in world.map_state.to_canonical_dict()["locations"]:
		var loc: Variant = world.map_state.get_location(int(entry["runtime_id"]))
		if loc == null:
			continue
		location_count += 1
		if not SGS.is_valid_subgrid(loc.subgrid_x, loc.subgrid_y):
			collisions.append("地点#%d 亚格越界(%d,%d)" % [loc.runtime_id, loc.subgrid_x, loc.subgrid_y])
			continue
		var key := SGS.subgrid_key(loc.subgrid_x, loc.subgrid_y)
		if seen_subgrid.has(key):
			collisions.append("亚格%s 同时被地点#%d 与 #%d 占用" % [key, int(seen_subgrid[key]), loc.runtime_id])
		else:
			seen_subgrid[key] = loc.runtime_id
	_check(failures, location_count > 0, "审计C: 建局后应存在地点。")
	_check(failures, collisions.is_empty(),
		"审计C: 地点与亚格必须一一对应，否则'同地点'不等价于'同亚格'：%s" % ", ".join(collisions))

	# D：关键拒绝路径 —— 异地物品必须不可接触（批次2 功法书链退出条件的反面）。
	var character: Variant = null
	for cid: int in world.characters.get_runtime_ids():
		var c: Variant = world.characters.get_character(cid)
		if c.life_state == &"alive":
			character = c
			break
	if character == null:
		failures.append("6B.5审计D: 建局后应存在存活人物。")
		return
	var remote_location_id := 0
	for entry2: Dictionary in world.map_state.to_canonical_dict()["locations"]:
		var rid := int(entry2["runtime_id"])
		if rid != character.location_runtime_id:
			remote_location_id = rid
			break
	if remote_location_id <= 0:
		failures.append("6B.5审计D: 需要一个异地地点用于构造拒绝路径。")
		return
	var scheduler := SCHEDULER_SCRIPT.new(config_result.catalog)

	var here_item := ITEM_SCRIPT.new()
	here_item.runtime_id = world.allocate_runtime_id()
	here_item.definition_id = &"item_breakthrough_pill"
	here_item.location_runtime_id = character.location_runtime_id
	_check(failures, scheduler._item_accessible(world, character, here_item),
		"审计D: 同地点物品必须可接触，否则批次2 功法书链在新空间中断裂。")

	var remote_item := ITEM_SCRIPT.new()
	remote_item.runtime_id = world.allocate_runtime_id()
	remote_item.definition_id = &"item_breakthrough_pill"
	remote_item.location_runtime_id = remote_location_id
	_check(failures, not scheduler._item_accessible(world, character, remote_item),
		"审计D: 异地物品必须不可接触（禁止隔空取物/同宏格顶替真实接触）。")


func _collect_gd_files(root: String) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(root)
	if dir == null:
		return out
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name.begins_with("."):
			name = dir.get_next()
			continue
		var full := root + "/" + name
		if dir.current_is_dir():
			out.append_array(_collect_gd_files(full))
		elif name.ends_with(".gd"):
			out.append(full)
		name = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


func _read(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	return f.get_as_text()


func _check(failures: Array[String], cond: bool, msg: String) -> void:
	if not cond:
		failures.append("6B.5 " + msg)
