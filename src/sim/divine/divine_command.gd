extends RefCounted

## 神灵干预命令数据模型
## MVP 仅支持两类干预（见 MVP 总纲 §6.11 / 神灵干预设计文档）：
##   - drop_item：位置投物（从预定义可投放物品库选一件，放到合法地图格仓储）
##   - wound：定向重伤（选一名人物施加重伤状态，不保证后续死亡或被图谋）
## 命令只在月报结束后的神灵安排窗口提交，作为针对下一月的命令锁定；
## 下月 start_month 时由 DivineInterventionService 应用，且只改变前提、不指定后续结果。
##
## 注意：本项目 Godot 4 版本对“类内用 class_name 自引用作返回类型”处理异常（脚本自编译失败、
## 全局类名无法注册、级联所有引用文件）。因此本文件不使用 class_name，
## 统一以 `const DC := preload(...)` 脚本常量在跨文件引用，且本文件内也用 DC 自引用实例化。

const DC := preload("res://src/sim/divine/divine_command.gd")
const TYPE_DROP_ITEM: StringName = &"drop_item"
const TYPE_WOUND: StringName = &"wound"

var command_id: int = 0
var intervention_type: StringName = &""
var item_definition_id: StringName = &""        # drop_item：投放物品定义 id（须属于可投放库）
var target_cell_runtime_id: int = 0             # drop_item：目标地图格 runtime_id
var target_character_runtime_id: int = 0        # wound：目标人物 runtime_id
var created_sim_tick: int = 0


func is_valid_shape() -> bool:
	if command_id <= 0 or created_sim_tick < 0:
		return false
	if intervention_type == TYPE_DROP_ITEM:
		return not item_definition_id.is_empty() and target_cell_runtime_id > 0
	if intervention_type == TYPE_WOUND:
		return target_character_runtime_id > 0
	return false


func to_canonical_dict() -> Dictionary:
	return {
		"command_id": command_id,
		"created_sim_tick": created_sim_tick,
		"intervention_type": String(intervention_type),
		"item_definition_id": String(item_definition_id),
		"target_cell_runtime_id": target_cell_runtime_id,
		"target_character_runtime_id": target_character_runtime_id,
	}


static func from_canonical_dict(data: Dictionary) -> DC:
	var cmd := DC.new()
	cmd.command_id = int(data.get("command_id", 0))
	cmd.created_sim_tick = int(data.get("created_sim_tick", 0))
	cmd.intervention_type = StringName(data.get("intervention_type", ""))
	cmd.item_definition_id = StringName(data.get("item_definition_id", ""))
	cmd.target_cell_runtime_id = int(data.get("target_cell_runtime_id", 0))
	cmd.target_character_runtime_id = int(data.get("target_character_runtime_id", 0))
	return cmd
