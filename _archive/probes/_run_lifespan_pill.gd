extends SceneTree

# 寿元丹服用机制端到端验证（T1 敏捷级：主路径 + 关键拒绝路径 + 封顶聚合）。
# 覆盖：持有服用→加寿/累计/记录/CD；CD 未好拒绝；达上限拒绝；超额封顶；升境提额。
const CULT_PROG := preload("res://src/sim/characters/cultivation_progression_service.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const LPC := preload("res://src/sim/config/lifespan_pill_config.gd")

const YEAR_TICKS: int = 365 * 1440
var _failures: Array[String] = []

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var loaded := ConfigService.new().load_default_manifest()
	if not loaded.is_success():
		_fail("配置加载失败")
		_print_and_quit()
		return
	var catalog: ConfigCatalog = loaded.catalog
	var world := WorldState.new()
	world.initialize(4818, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = preload("res://src/sim/bootstrap/world_bootstrap_service.gd").new().bootstrap(world, catalog)
	if not errors.is_empty():
		_fail("建局失败: %s" % str(errors))
		_print_and_quit()
		return
	world.sim_clock.advance_by(10)
	var character: Variant = world.characters.get_character_by_definition_id(&"character_shen_hengyue")
	character.decision_state.foreground_job_runtime_id = 0
	character.realm_definition_id = &"realm_fetal_breath"  # 锁定为胎息境，使"加寿上限=16.5年"与升境提额对比成立
	if character == null or character.life_state != &"alive":
		_fail("取测试角色失败")
		_print_and_quit()
		return

	# —— 主路径：持有仙寿丹(3年) → 服用 → 加寿+累计+记录+消耗 ——
	var before: int = int(character.cultivation_state.remaining_lifespan_sim_ticks)
	var pill: Variant = _give_pill(world, character, &"item_lifespan_pill_immortal")
	var cp := CULT_PROG.new(catalog)
	var start_res: Dictionary = cp.start_use_lifespan_pill(world, character.runtime_id, pill.runtime_id)
	print("DBG start_res=", start_res, " fg=", character.decision_state.foreground_job_runtime_id, " life=", character.life_state, " ls=", character.lifespan_pill_extension_sim_ticks if false else "", " ext=", int(character.cultivation_state.lifespan_pill_extension_sim_ticks), " lastpill=", int(character.cultivation_state.last_pill_consumed_sim_tick), " tick=", world.absolute_sim_tick)
	_expect(start_res.get("accepted", false), "start_use_lifespan_pill 应被接受")
	var job: Variant = _find_job(character, int(start_res.get("job_runtime_id", 0)))
	_expect(job != null, "应已创建服用 Job")
	var complete_res: Dictionary = cp.complete_growth_job(world, character, job)
	_expect(bool(complete_res.get("succeeded", false)), "服用应成功结算")
	var added: int = int(complete_res.get("event_specs", [{}])[0].get("payload", {}).get("added_lifespan_sim_ticks", -1)) if not complete_res.get("event_specs", []).is_empty() else -1
	_expect(added == 3 * YEAR_TICKS, "仙寿丹应加寿 3 年，实际=%d" % added)
	_expect(int(character.cultivation_state.remaining_lifespan_sim_ticks) == before + 3 * YEAR_TICKS, "remaining_lifespan 应增加 3 年")
	_expect(int(character.cultivation_state.lifespan_pill_extension_sim_ticks) == 3 * YEAR_TICKS, "累计加寿应记录 3 年")
	_expect(int(character.cultivation_state.last_pill_consumed_sim_tick) == world.absolute_sim_tick, "应记录本次服用时刻")
	_expect(_owns_pill(world, character) == false, "服用后丹药应被消耗")

	# —— 关键拒绝路径 1：CD 未好（刚服完）立即再服 → 拒绝 ——
	var pill2: Variant = _give_pill(world, character, &"item_lifespan_pill_immortal")
	character.decision_state.foreground_job_runtime_id = 0  # 模拟调度器结算后复位
	var cd_res: Dictionary = cp.start_use_lifespan_pill(world, character.runtime_id, pill2.runtime_id)
	_expect(not cd_res.get("accepted", false) and String(cd_res.get("reason_code", "")) == "lifespan_pill_cooldown_active", "CD 未好应拒绝(cooldown_active)")
	# 清理未服用的丹
	world.items.remove(pill2.runtime_id)

	# —— 关键拒绝路径 2：已达当前境界加寿上限 → 拒绝 ——
	character.cultivation_state.last_pill_consumed_sim_tick = -1  # 解除 CD
	var cap: int = LPC.cap_sim_ticks(character.realm_definition_id)
	character.cultivation_state.lifespan_pill_extension_sim_ticks = cap  # 顶满
	var pill3: Variant = _give_pill(world, character, &"item_lifespan_pill_immortal")
	character.decision_state.foreground_job_runtime_id = 0
	var cap_res: Dictionary = cp.start_use_lifespan_pill(world, character.runtime_id, pill3.runtime_id)
	_expect(not cap_res.get("accepted", false) and String(cap_res.get("reason_code", "")) == "lifespan_pill_cap_reached", "达上限应拒绝(cap_reached)")
	world.items.remove(pill3.runtime_id)
	character.cultivation_state.lifespan_pill_extension_sim_ticks = 0

	# —— 封顶聚合：临近上限时服用高阶丹应被夹到剩余余量 ——
	character.cultivation_state.last_pill_consumed_sim_tick = -1
	character.cultivation_state.lifespan_pill_extension_sim_ticks = cap - YEAR_TICKS  # 仅剩 1 年余量
	var pill4: Variant = _give_pill(world, character, &"item_lifespan_pill_immortal")  # 想加 3 年
	character.decision_state.foreground_job_runtime_id = 0
	var s4: Dictionary = cp.start_use_lifespan_pill(world, character.runtime_id, pill4.runtime_id)
	_expect(s4.get("accepted", false), "余量内应可开始服用")
	var j4: Variant = _find_job(character, int(s4.get("job_runtime_id", 0)))
	var c4: Dictionary = cp.complete_growth_job(world, character, j4)
	var added4: int = int(c4.get("event_specs", [{}])[0].get("payload", {}).get("added_lifespan_sim_ticks", -1)) if not c4.get("event_specs", []).is_empty() else -1
	_expect(added4 == YEAR_TICKS, "超额应封顶到剩余 1 年，实际=%d" % added4)
	_expect(int(character.cultivation_state.lifespan_pill_extension_sim_ticks) == cap, "累计加寿不应超上限")

	# —— 升境提额：换更高境界 → cap 增大、已吃年数保留、可再服 ——
	character.cultivation_state.last_pill_consumed_sim_tick = -1
	character.realm_definition_id = &"realm_zifu"  # 紫府 cap=48 年 >> 16.5 年
	var cap_zifu: int = LPC.cap_sim_ticks(&"realm_zifu")
	_expect(cap_zifu > cap, "紫府加寿上限应高于胎息")
	var pill5: Variant = _give_pill(world, character, &"item_lifespan_pill_immortal")
	character.decision_state.foreground_job_runtime_id = 0
	var s5: Dictionary = cp.start_use_lifespan_pill(world, character.runtime_id, pill5.runtime_id)
	print("DBG realm cap=", cap, " cap_zifu=", cap_zifu, " ext=", int(character.cultivation_state.lifespan_pill_extension_sim_ticks), " s5=", s5)
	_expect(s5.get("accepted", false), "升境后仍有余量应可再服")
	var j5: Variant = _find_job(character, int(s5.get("job_runtime_id", 0)))
	var c5: Dictionary = cp.complete_growth_job(world, character, j5)
	_expect(int(character.cultivation_state.lifespan_pill_extension_sim_ticks) == cap + 3 * YEAR_TICKS, "升境后已吃年数保留并累加")

	_print_and_quit()

func _give_pill(world: Variant, character: Variant, definition_id: StringName) -> Variant:
	var pill := ITEM_SCRIPT.new()
	pill.runtime_id = world.allocate_runtime_id()
	pill.definition_id = definition_id
	pill.quantity = 1
	pill.is_stackable = true
	pill.max_stack = 99
	pill.owner_character_runtime_id = character.runtime_id
	pill.claimant_kind = &"character"
	pill.claimant_runtime_id = character.runtime_id
	world.items.add(pill)
	return pill

func _find_job(character: Variant, runtime_id: int) -> Variant:
	for j: Variant in character.decision_state.jobs:
		if j.runtime_id == runtime_id:
			return j
	return null

func _owns_pill(world: Variant, character: Variant) -> bool:
	for item: Variant in world.items.get_items_owned_by(character.runtime_id):
		if LPC.is_lifespan_pill(item.definition_id):
			return true
	return false

func _expect(value: bool, message: String) -> void:
	if not value:
		_fail(message)

func _fail(message: String) -> void:
	_failures.append(message)

func _print_and_quit() -> void:
	if _failures.is_empty():
		print("LIFESPAN_PILL_OK")
		quit(0)
	else:
		print("LIFESPAN_PILL_FAIL (%d):" % _failures.size())
		for f: String in _failures:
			print("  - " + f)
		quit(1)
