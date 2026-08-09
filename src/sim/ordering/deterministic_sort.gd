class_name DeterministicSort
extends RefCounted

## 确定性排序工具（2026-08-09 建立）
##
## 【为什么必须存在】
## Godot 的 `StringName::operator<` 实现是 `return _data < p_name._data;`——
## 比较的是**内部驻留指针地址**，不是字典序。因此对 `Array[StringName]` 直接调用
## `Array.sort()` 得到的顺序取决于「这些 StringName 在本进程中被首次驻留的先后」，
## 而不是内容本身。
##
## 后果（真实踩过的坑）：
##   1. 同一进程内先跑过别的世界 → 全局 StringName 表被"污染" → 后续世界的排序结果改变；
##   2. 读档时才从字符串重新驻留的 id，其指针序与连续跑不同 →
##      「存档后读档再跑」与「连续跑」出现真实行为分歧（技能选取、保留槽位等），
##      并非仅哈希漂移。
##
## 【铁律】
## 任何进入仿真状态、规范化哈希、或被随机流按下标抽样的 `Array[StringName]`，
## 一律用本工具排序，禁止直接 `.sort()`。
## 巡检脚本：`tools/scan_stringname_sort.py`（CI/提交前可跑）。


## 就地按字典序（UTF-8 码点序）稳定排序 StringName 数组。
## 内容相同 → 顺序必然相同，与进程历史无关。
static func string_names_in_place(values: Array[StringName]) -> void:
	values.sort_custom(func(left: StringName, right: StringName) -> bool:
		return String(left) < String(right)
	)


## 返回排序后的新数组，不改动入参。
static func string_names(values: Array[StringName]) -> Array[StringName]:
	var result: Array[StringName] = values.duplicate()
	string_names_in_place(result)
	return result


## 就地排序「可能混有 String / StringName」的通用数组（如 Dictionary.keys()）。
## 统一转 String 比较，避免同样的指针序陷阱。
static func mixed_string_keys_in_place(values: Array) -> void:
	values.sort_custom(func(left: Variant, right: Variant) -> bool:
		return String(left) < String(right)
	)
