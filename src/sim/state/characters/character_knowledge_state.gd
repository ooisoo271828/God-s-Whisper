class_name CharacterKnowledgeState
extends RefCounted

# 稀疏个人知识库：人物ID → 知识条目集合
# 知识档位：1听闻 2识得 3熟知 4通晓
const LEVEL_HEARD: int = 1
const LEVEL_KNOWN: int = 2
const LEVEL_FAMILIAR: int = 3
const LEVEL_MASTERED: int = 4

var entries: Dictionary = {}  # "object_kind:object_id" -> {kind, object_id, level, source, updated_sim_tick}
var version: int = 0


func gain_knowledge(object_kind: StringName, object_id: StringName, level: int, source: StringName, sim_tick: int) -> void:
	if object_kind.is_empty() or object_id.is_empty():
		return
	var key := "%s:%s" % [String(object_kind), String(object_id)]
	var clamped_level := clampi(level, LEVEL_HEARD, LEVEL_MASTERED)
	var existing: Dictionary = entries.get(key, {})
	var current_level := int(existing.get("level", 0))
	if current_level >= clamped_level:
		# 已有更高或相同档位，仅当来源更权威时刷新来源
		if current_level == clamped_level and not existing.get("source", "").is_empty():
			return
		return
	entries[key] = {
		"kind": String(object_kind),
		"object_id": String(object_id),
		"level": clamped_level,
		"source": String(source),
		"updated_sim_tick": sim_tick,
	}
	version += 1


func get_knowledge_level(object_kind: StringName, object_id: StringName) -> int:
	var key := "%s:%s" % [String(object_kind), String(object_id)]
	return int(entries.get(key, {}).get("level", 0))


func get_entry_count() -> int:
	return entries.size()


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
			"source": String(entry.get("source", "")),
			"updated_sim_tick": int(entry.get("updated_sim_tick", 0)),
		})
	return {"entries": sorted_entries, "version": version}
