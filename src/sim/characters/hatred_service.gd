class_name HatredService
extends RefCounted

# 仇恨表唯一权威入口（归并：死亡复仇 + 战败夺物 + 清理）。
#
# 背景：仇恨此前只在 CharacterDeathService 内联生成，且无去重、无上限、无清理，
# 而 hatred_entries 既进状态哈希又驱动 95% 处决概率 —— 长跑必然膨胀且产生"幽灵仇恨"
# （仇恨者或仇敌已死仍留表）。本服务统一三件事：
#   1. 生成：死亡复仇（同门/在场者 → 凶手）、战败夺物（败者 → 胜者）
#   2. 约束：同 (hater,target) 去重；单人仇敌数上限，超限不再新增（保留最早的因果）
#   3. 清理：角色死亡时清除其作为仇恨者的条目，以及以其为仇敌的条目（复仇已达成）
#
# 确定性：条目按追加顺序入表，删除保序；不使用随机流，不依赖 Dictionary 迭代顺序。

const MAX_TARGETS_PER_HATER: int = 6


## 建立单条仇恨。已存在同 (hater,target) 或超出上限则跳过。返回是否新增。
static func establish(world_state: Variant, hater_runtime_id: int, target_runtime_id: int, reason: String) -> bool:
	if world_state == null or world_state.hatred_entries == null:
		return false
	if hater_runtime_id <= 0 or target_runtime_id <= 0 or hater_runtime_id == target_runtime_id:
		return false
	var existing_targets: int = 0
	for entry: Dictionary in world_state.hatred_entries:
		if int(entry.get("hater_runtime_id", 0)) != hater_runtime_id:
			continue
		if int(entry.get("target_runtime_id", 0)) == target_runtime_id:
			return false  # 去重：同一对仇怨只记一次
		existing_targets += 1
	if existing_targets >= MAX_TARGETS_PER_HATER:
		return false
	world_state.hatred_entries.append({
		"hater_runtime_id": hater_runtime_id,
		"target_runtime_id": target_runtime_id,
		"established_sim_tick": world_state.absolute_sim_tick,
		"reason": reason,
	})
	return true


## 死亡复仇：死者的同门（无宗门则同地在场者）中"认得凶手"的人对凶手结仇。
static func establish_for_death(world_state: Variant, deceased: Variant, murderer_runtime_id: int) -> int:
	if world_state == null or deceased == null or murderer_runtime_id <= 0:
		return 0
	var members: Array[int] = []
	if deceased.organization_runtime_id > 0:
		var organization: Variant = world_state.organizations.get_organization(deceased.organization_runtime_id)
		if organization != null:
			members = organization.member_character_runtime_ids.duplicate()
	else:
		for character_runtime_id: int in world_state.characters.get_runtime_ids():
			var other: Variant = world_state.characters.get_character(character_runtime_id)
			if other != null and other.life_state == &"alive" and other.location_runtime_id == deceased.location_runtime_id:
				members.append(character_runtime_id)
	var created: int = 0
	var reason: String = "vengeance_for_" + str(deceased.runtime_id)
	for member_id: int in members:
		if member_id == murderer_runtime_id or member_id == deceased.runtime_id:
			continue
		var member: Variant = world_state.characters.get_character(member_id)
		if member == null or member.life_state != &"alive":
			continue
		if member.decision_state == null or member.decision_state.cognition == null:
			continue
		if not member.decision_state.cognition.known_character_runtime_ids.has(murderer_runtime_id):
			continue
		if establish(world_state, member_id, murderer_runtime_id, reason):
			created += 1
	return created


## 战败夺物：被夺物的败者对胜者结仇（幸存才有意义；死者由 establish_for_death 走同门复仇）。
## 同门中"认得胜者"的人按 witness 规则一并结仇，使夺物同样能推动宗门层面的恩怨。
static func establish_for_plunder(world_state: Variant, loser_runtime_id: int, winner_runtime_id: int) -> int:
	if world_state == null or loser_runtime_id <= 0 or winner_runtime_id <= 0:
		return 0
	var loser: Variant = world_state.characters.get_character(loser_runtime_id)
	if loser == null or loser.life_state != &"alive":
		return 0
	var created: int = 0
	var reason: String = "plundered_by_" + str(winner_runtime_id)
	if establish(world_state, loser_runtime_id, winner_runtime_id, reason):
		created += 1
	if loser.organization_runtime_id > 0:
		var organization: Variant = world_state.organizations.get_organization(loser.organization_runtime_id)
		if organization != null:
			var member_ids: Array[int] = organization.member_character_runtime_ids.duplicate()
			member_ids.sort()
			for member_id: int in member_ids:
				if member_id == loser_runtime_id or member_id == winner_runtime_id:
					continue
				var member: Variant = world_state.characters.get_character(member_id)
				if member == null or member.life_state != &"alive":
					continue
				if member.decision_state == null or member.decision_state.cognition == null:
					continue
				if not member.decision_state.cognition.known_character_runtime_ids.has(winner_runtime_id):
					continue
				if establish(world_state, member_id, winner_runtime_id, reason):
					created += 1
	return created


## 角色退场清理：清除其作为仇恨者的条目（人已死，恨随之消）与以其为仇敌的条目（复仇已达成）。
## 返回清除条目数。保序删除，不影响确定性。
static func purge_character(world_state: Variant, character_runtime_id: int) -> int:
	if world_state == null or world_state.hatred_entries == null or character_runtime_id <= 0:
		return 0
	var kept: Array[Dictionary] = []
	var removed: int = 0
	for entry: Dictionary in world_state.hatred_entries:
		if int(entry.get("hater_runtime_id", 0)) == character_runtime_id or int(entry.get("target_runtime_id", 0)) == character_runtime_id:
			removed += 1
			continue
		kept.append(entry)
	if removed > 0:
		world_state.hatred_entries.assign(kept)
	return removed


## 查询：某人是否记恨某人（战斗处决判定用，避免各处重复线性扫描写法不一）。
static func has_hatred(world_state: Variant, hater_runtime_id: int, target_runtime_id: int) -> bool:
	if world_state == null or world_state.hatred_entries == null:
		return false
	for entry: Dictionary in world_state.hatred_entries:
		if int(entry.get("hater_runtime_id", 0)) == hater_runtime_id and int(entry.get("target_runtime_id", 0)) == target_runtime_id:
			return true
	return false
