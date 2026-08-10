class_name InteractionResolver
extends RefCounted

const TRADE_SCRIPT := preload("res://src/sim/economy/trade_service.gd")
const SGS := preload("res://src/sim/state/map/spatial_grid_service.gd")
const COMBAT_INITIATION_CHANCE: int = 5  # 5% 随机冲突（调参：5→3→5，唤醒 0 干预下的自然张力）
const RUMOR_WINDOW_TICKS: int = 30 * 1440 * 2  # 2 个标准月内的新事件进入传播场

var _trades: RefCounted


func _init(catalog: ConfigCatalog = null) -> void:
	_trades = TRADE_SCRIPT.new(catalog)


func execute(world_state: WorldState) -> Array[String]:
	var errors: Array[String] = _trades.get_errors()
	if errors.is_empty():
		_trades.expire_due_offers(world_state)
	_attempt_combat_initiations(world_state)
	_propagate_rumors(world_state)
	_characters_hear_rumors(world_state)
	return errors


# 传播场：从事件库取出本Tick及之前的重要事件，注入对应地点传播场
func _propagate_rumors(world_state: WorldState) -> void:
	if world_state == null or world_state.rumor_fields == null:
		return
	world_state.rumor_fields.expire_all(world_state.absolute_sim_tick)
	var recent: Array = world_state.event_store.get_recent_events(64)
	for event: DomainEvent in recent:
		if int(event.world_tick) < world_state.absolute_sim_tick - RUMOR_WINDOW_TICKS:
			continue
		var payload: Dictionary = event.structured_payload
		var location_id := int(payload.get("location_runtime_id", 0))
		if location_id <= 0:
			location_id = int(payload.get("cell_runtime_id", 0))
			if location_id > 0:
				location_id = 0  # cell 不是 location，跳过
		if location_id <= 0:
			# 尝试从 actor 位置推导
			if not event.actor_ids.is_empty():
				var actor: Variant = world_state.characters.get_character(int(event.actor_ids[0]))
				if actor != null:
					location_id = actor.location_runtime_id
		if location_id <= 0:
			continue
		var importance: StringName = &"important"
		var field: Variant = world_state.rumor_fields.get_or_create_field(location_id)
		var actor_id: int = int(payload.get("character_runtime_id", 0)) if payload.has("character_runtime_id") else (int(event.actor_ids[0]) if not event.actor_ids.is_empty() else 0)
		field.add_rumor(
			event.event_type, actor_id,
			int(payload.get("target_runtime_id", 0)), _extract_item_id(payload),
			int(event.world_tick), importance, _rumor_summary(event)
		)


# 从事件负载中提取物品信息：多种物品事件字段统一识别
func _extract_item_id(payload: Dictionary) -> int:
	if payload.has("item_runtime_id"):
		return int(payload["item_runtime_id"])
	var created: Array = payload.get("created_item_runtime_ids", [])
	if not created.is_empty():
		return int(created[0])
	var gained: Array = payload.get("gained_ids", [])
	if not gained.is_empty():
		return int(gained[0])
	var dropped: Array = payload.get("dropped_item_runtime_ids", [])
	if not dropped.is_empty():
		return int(dropped[0])
	return 0


func _rumor_summary(event: DomainEvent) -> String:
	var payload: Dictionary = event.structured_payload
	return "%s: %s" % [String(event.result_code), JSON.stringify(payload).left(60)]


# 人物见闻：同地点人物听闻传播场中的近期事件
func _characters_hear_rumors(world_state: WorldState) -> void:
	if world_state == null or world_state.rumor_fields == null:
		return
	for character_runtime_id: int in world_state.characters.get_runtime_ids():
		var character: Variant = world_state.characters.get_character(character_runtime_id)
		if character == null or character.life_state != &"alive":
			continue
		var field: Variant = world_state.rumor_fields.get_field(character.location_runtime_id)
		if field == null:
			continue
		var rumors: Array[Dictionary] = field.get_recent_rumors(3)
		for rumor: Dictionary in rumors:
			character.decision_state.cognition.hear_rumor(world_state, character.runtime_id, rumor)
			# 听闻→知识：听到带物品的传闻 → 对该物品获得"听闻"档知识
			if character.knowledge_state != null and int(rumor.get("item_id", 0)) > 0:
				var item: Variant = world_state.items.get_item(int(rumor["item_id"]))
				if item != null:
					character.knowledge_state.gain_knowledge(
						&"item", item.definition_id, character.knowledge_state.LEVEL_HEARD, &"rumor", world_state.absolute_sim_tick
					)


func _attempt_combat_initiations(world_state: WorldState) -> void:
	if world_state == null or world_state.combat_service == null or not world_state.combat_enabled:
		return
	# 遭遇按「地点(location)」分组：角色实际在地点层聚集（目的地覆盖 ~78.7%），同地点即视为可交战。
	# 批次7 曾按亚格分组，但地点跨多个亚格、亚格粒度过细，导致同地点不同亚格者永不交战，
	# 抢夺链中段断点。攻击抢夺应发生在目标所在地点，故改回地点分组。随机/复仇同在此粒度处理。
	# 确定性铁律：分组键用 int（location_runtime_id）而非 String，遍历前显式排序；Godot Dictionary 迭代顺序不保证
	var characters_by_location: Dictionary = {}
	for character_runtime_id: int in world_state.characters.get_runtime_ids():
		var character: Variant = world_state.characters.get_character(character_runtime_id)
		if character == null or character.life_state != &"alive":
			continue
		var loc_id := int(character.location_runtime_id)
		if not characters_by_location.has(loc_id):
			characters_by_location[loc_id] = []
		(characters_by_location[loc_id] as Array).append(character)
	var location_ids: Array = characters_by_location.keys()
	location_ids.sort()
	for loc_id: int in location_ids:
		var chars: Array = characters_by_location[loc_id]
		if chars.size() < 2:
			continue
		# 先处理复仇：同地存在仇恨目标时高概率发起战斗
		_attempt_vengeance_combat(world_state, chars)
		# 再处理"动机抢夺"：人物需要某物品且知晓他人持有 → 发起抢夺
		_attempt_motivated_plunder(world_state, chars)
		# 再处理随机冲突（无明确动机但同处一地、高冒险者可能滋事）
		chars.sort_custom(func(a: Variant, b: Variant) -> bool:
			var a_eff: Dictionary = a.decision_state.personality.get_effective_values()
			var b_eff: Dictionary = b.decision_state.personality.get_effective_values()
			var a_risk := int(a_eff.get("risk_taking", 50))
			var b_risk := int(b_eff.get("risk_taking", 50))
			if a_risk != b_risk:
				return a_risk > b_risk
			return int(a.runtime_id) < int(b.runtime_id)  # tie-breaker：sort_custom 非稳定，需全序键
		)
		for i in range(chars.size()):
			var attacker: Variant = chars[i]
			if attacker.decision_state.foreground_job_runtime_id > 0:
				continue  # Busy characters don't start fights
			if _has_active_combat(world_state, attacker.runtime_id):
				continue
			for j in range(i + 1, chars.size()):
				var target: Variant = chars[j]
				if target.decision_state.foreground_job_runtime_id > 0:
					continue
				var eff: Dictionary = attacker.decision_state.personality.get_effective_values()
				var risk: int = int(eff.get("risk_taking", 50))
				var harm: int = int(eff.get("harm_attitude", 50))
				var chance: int = COMBAT_INITIATION_CHANCE * risk / 50
				if harm < 30:
					chance = chance * 2 / 3  # Less harmful characters less likely to attack
				var roll: int = world_state.draw_random_u32(&"combat_initiation") % 100
				if roll < chance:
					var combat_id: int = world_state.combat_service.initiate_combat(attacker.runtime_id, target.runtime_id, world_state)
					if combat_id > 0:
						world_state.event_store.append(_combat_event(combat_id, attacker.runtime_id, target.runtime_id, world_state))


# 复仇：同地存在仇恨目标（死者亲友）时，高概率向凶手发起战斗
func _attempt_vengeance_combat(world_state: WorldState, chars: Array) -> void:
	if world_state == null or world_state.hatred_entries.is_empty():
		return
	var already_combat: Dictionary = {}
	for p: Variant in chars:
		if _has_active_combat(world_state, p.runtime_id):
			already_combat[p.runtime_id] = true
	for avenger: Variant in chars:
		if avenger.decision_state.foreground_job_runtime_id > 0 or already_combat.has(avenger.runtime_id):
			continue
		var target_id := 0
		for hatred: Dictionary in world_state.hatred_entries:
			if int(hatred["hater_runtime_id"]) == avenger.runtime_id:
				target_id = int(hatred["target_runtime_id"])
				break
		if target_id <= 0 or already_combat.has(target_id):
			continue
		var found := false
		for candidate: Variant in chars:
			if candidate.runtime_id == target_id and candidate.life_state == &"alive":
				found = true
				break
		if not found:
			continue
		var eff: Dictionary = avenger.decision_state.personality.get_effective_values()
		var risk: int = int(eff.get("risk_taking", 50))
		var base_chance := 60
		if risk < 40:
			base_chance -= 20
		var roll: int = world_state.draw_random_u32(&"combat_initiation") % 100
		if roll >= base_chance:
			continue
		var combat_id: int = world_state.combat_service.initiate_combat(avenger.runtime_id, target_id, world_state)
		if combat_id > 0:
			world_state.event_store.append(_combat_event(combat_id, avenger.runtime_id, target_id, world_state, &"vengeance"))
			already_combat[avenger.runtime_id] = true
			already_combat[target_id] = true


# 动机抢夺：人物有明确资源需求（突破材料等），知晓同地他人持有，即发起抢夺战斗
func _attempt_motivated_plunder(world_state: WorldState, chars: Array) -> void:
	var already_combat: Dictionary = {}
	for p: Variant in chars:
		if _has_active_combat(world_state, p.runtime_id):
			already_combat[p.runtime_id] = true
	for attacker: Variant in chars:
		if attacker.decision_state.foreground_job_runtime_id > 0 or already_combat.has(attacker.runtime_id):
			continue
		var needed_definition := _plunder_need(world_state, attacker)
		if needed_definition.is_empty():
			continue
		var target: Variant = _find_holder_among(world_state, attacker, chars, needed_definition, already_combat)
		if target == null:
			continue
		var eff: Dictionary = attacker.decision_state.personality.get_effective_values()
		var risk: int = int(eff.get("risk_taking", 50))
		var harm: int = int(eff.get("harm_attitude", 50))
		var base_chance := 40  # 有明确需求时的抢夺倾向（调参：70→35→25→40，沿抢资源行为链唤醒自然冲突）
		if risk < 40:
			base_chance -= 15
		if harm < 30:
			base_chance -= 10
		var roll: int = world_state.draw_random_u32(&"combat_initiation") % 100
		if roll >= base_chance:
			continue
		var combat_id: int = world_state.combat_service.initiate_combat(attacker.runtime_id, target.runtime_id, world_state, needed_definition)
		if combat_id > 0:
			world_state.event_store.append(_combat_event(combat_id, attacker.runtime_id, target.runtime_id, world_state, &"plunder"))
			already_combat[attacker.runtime_id] = true


# 人物最急需的抢夺物：优先大阶段核心，其次小阶段丹
func _plunder_need(world_state: WorldState, character: Variant) -> StringName:
	# 与规划侧一致：扫描已知熟人持有、本角色想要（突破材料/道途功法）的物品。
	for known_id: int in character.decision_state.cognition.known_character_runtime_ids:
		if known_id == character.runtime_id:
			continue
		if _character_trust(character, known_id) >= 30:
			continue
		var holder: Variant = world_state.characters.get_character(known_id)
		if holder == null or holder.life_state != &"alive":
			continue
		for item: Variant in world_state.items.get_items_owned_by(known_id):
			if _wants_item(world_state, character, item):
				return item.definition_id
	return &""


func _wants_item(world_state: WorldState, character: Variant, item: Variant) -> bool:
	var iid: StringName = item.definition_id
	if _owns_definition(world_state, character, iid):
		return false
	var cult: Variant = character.cultivation_state
	if iid == &"item_breakthrough_pill":
		return cult.substage_index < 3 and cult.progress_to_next_realm >= 800
	if iid == &"item_realm_core":
		return cult.substage_index == 3 and cult.progress_to_next_realm >= 6000
	if _is_technique_manual(iid):
		for ch: StringName in item.content_chapter_ids:
			if not cult.mastered_chapter_ids.has(ch):
				return true
	return false


func _is_technique_manual(iid: StringName) -> bool:
	var s := String(iid)
	return s.begins_with("item_book") or s.begins_with("item_manual")


func _owns_definition(world_state: WorldState, character: Variant, definition_id: StringName) -> bool:
	for item: Variant in world_state.items.get_items_owned_by(character.runtime_id):
		if item.definition_id == definition_id:
			return true
	return false


func _find_holder_among(world_state: WorldState, attacker: Variant, chars: Array, definition_id: StringName, already_combat: Dictionary) -> Variant:
	for candidate: Variant in chars:
		if candidate.runtime_id == attacker.runtime_id or already_combat.has(candidate.runtime_id):
			continue
		if candidate.decision_state.foreground_job_runtime_id > 0:
			continue
		# 有限认知：只抢夺自己已知的人物
		if not attacker.decision_state.cognition.known_character_runtime_ids.has(candidate.runtime_id):
			continue
		# 道义：不抢信任度高的熟人（社交沉淀出的关系会保护目标）
		if _character_trust(attacker, candidate.runtime_id) >= 30:
			continue
		if _owns_definition(world_state, candidate, definition_id):
			return candidate
	return null


func _character_trust(character: Variant, target_runtime_id: int) -> int:
	for relationship: Variant in character.decision_state.relationships:
		if relationship.target_kind == &"character" and relationship.target_runtime_id == target_runtime_id:
			return relationship.trust
	return 0


# 从见闻中寻找"已知某人物在某地持有目标物"的追猎线索
func _find_holder_from_rumors(world_state: WorldState, attacker: Variant, definition_id: StringName) -> Dictionary:
	for info: RefCounted in attacker.decision_state.cognition.info_items:
		if info.kind != &"rumor" or int(info.object_runtime_id) <= 0:
			continue
		var item_id := int(info.object_runtime_id)
		var holder_id := int(info.subject_runtime_id)
		if holder_id <= 0 or holder_id == attacker.runtime_id:
			continue
		info.read_by_decision = true
		var item: Variant = world_state.items.get_item(item_id)
		if item == null or item.definition_id != definition_id:
			continue
		# 只追猎已知人物（有限认知），且目标活着
		if not attacker.decision_state.cognition.known_character_runtime_ids.has(holder_id):
			continue
		var holder: Variant = world_state.characters.get_character(holder_id)
		if holder == null or holder.life_state != &"alive":
			continue
		if holder.location_runtime_id == attacker.location_runtime_id:
			continue  # 同地由直接抢夺处理
		return {"character_id": holder_id, "location_id": holder.location_runtime_id}
	return {}


func _has_active_combat(world_state: WorldState, character_runtime_id: int) -> bool:
	var instances: Array = world_state.combat_service.to_canonical_array()
	for instance: Dictionary in instances:
		if int(instance["state"]) == CombatInstance.State.ACTIVE:
			for participant: Dictionary in instance["participants"]:
				if int(participant["runtime_id"]) == character_runtime_id:
					return true
	return false


func _combat_event(combat_runtime_id: int, attacker_id: int, target_id: int, world_state: WorldState, reason: StringName = &"conflict") -> Variant:
	var event := DomainEvent.new()
	event.event_id = world_state.allocate_runtime_id()
	event.event_type = &"combat_initiated"
	event.world_tick = world_state.absolute_sim_tick
	event.result_code = &"combat_started"
	event.structured_payload = {
		"attacker_runtime_id": attacker_id,
		"combat_runtime_id": combat_runtime_id,
		"reason": String(reason),
		"target_runtime_id": target_id,
	}
	var attacker: Variant = world_state.characters.get_character(attacker_id)
	var target: Variant = world_state.characters.get_character(target_id)
	event.actor_ids = [attacker_id, target_id]
	event.order_key = StableOrderKey.new()
	event.order_key.due_sim_tick = world_state.absolute_sim_tick
	event.order_key.simulation_phase_priority = 0
	event.order_key.event_type_priority = 0
	event.order_key.source_runtime_id = attacker_id
	event.order_key.creation_sequence = world_state.allocate_creation_sequence()
	return event
