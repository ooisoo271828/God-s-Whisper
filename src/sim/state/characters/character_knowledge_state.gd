class_name CharacterKnowledgeState
extends RefCounted

# 稀疏个人知识库：人物ID → 知识条目集合
# 知识档位：1听闻 2识得 3熟知 4通晓
const LEVEL_HEARD: int = 1
const LEVEL_KNOWN: int = 2
const LEVEL_FAMILIAR: int = 3
const LEVEL_MASTERED: int = 4

var entries: Dictionary = {}  # "object_kind:object_id" -> {kind, object_id, level, progress, source, updated_sim_tick}
var version: int = 0


func gain_knowledge(object_kind: StringName, object_id: StringName, level: int, source: StringName, sim_tick: int) -> void:
	if object_kind.is_empty() or object_id.is_empty():
		return
	var key := "%s:%s" % [String(object_kind), String(object_id)]
	var clamped_level := clampi(level, LEVEL_HEARD, LEVEL_MASTERED)
	var existing: Dictionary = entries.get(key, {})
	var current_level := int(existing.get("level", 0))
	if current_level >= clamped_level:
		if current_level == clamped_level and not existing.get("source", "").is_empty():
			return
		return
	entries[key] = {
		"kind": String(object_kind),
		"object_id": String(object_id),
		"level": clamped_level,
		"progress": 0,
		"source": String(source),
		"updated_sim_tick": sim_tick,
	}
	version += 1


# 批次5 / 5D：研究/整理进度——进度满 100 升档（听闻->识得->熟知->通晓），进度清零进入下一档（更慢）。
# 返回升档后的 level（未变返回当前 level）。
func add_progress(object_kind: StringName, object_id: StringName, amount: int, source: StringName, sim_tick: int) -> int:
	if object_kind.is_empty() or object_id.is_empty() or amount <= 0:
		return get_knowledge_level(object_kind, object_id)
	var key := "%s:%s" % [String(object_kind), String(object_id)]
	var existing: Dictionary = entries.get(key, {})
	var current_level := int(existing.get("level", 0))
	if current_level <= 0:
		current_level = LEVEL_HEARD
	var progress := int(existing.get("progress", 0)) + amount
	while progress >= 100 and current_level < LEVEL_MASTERED:
		current_level += 1
		progress -= 100
	entries[key] = {
		"kind": String(object_kind),
		"object_id": String(object_id),
		"level": current_level,
		"progress": mini(progress, 99),
		"source": String(source),
		"updated_sim_tick": sim_tick,
	}
	version += 1
	return current_level


func get_knowledge_level(object_kind: StringName, object_id: StringName) -> int:
	var key := "%s:%s" % [String(object_kind), String(object_id)]
	return int(entries.get(key, {}).get("level", 0))


func get_entry_count() -> int:
	return entries.size()


# S8：是否认知到至少一条指定类别知识（如 technique 功法书）。用于"认知掌握传承"类判定（认知≠掌握）。
func has_any_knowledge_of_kind(object_kind: StringName) -> bool:
	var prefix := "%s:" % String(object_kind)
	for key: String in entries.keys():
		if key.begins_with(prefix):
			return true
	return false


func to_canonical_dict() -> Dictionary:
	var sorted_entries: Array[Dictionary] = []
	var keys: Array = entries.keys()
	keys.sort()
	for key: Variant in keys:
		var entry: Dictionary = entries[key]
		sorted_entries.append({
			"kind": String(entry.get("kind", "")),
			"object_id": String(entry.get("object_id", "")),
			"level": int(entry.get("level", 0)),
			"progress": int(entry.get("progress", 0)),
			"source": String(entry.get("source", "")),
			"updated_sim_tick": int(entry.get("updated_sim_tick", 0)),
		})
	return {"entries": sorted_entries, "version": version}
