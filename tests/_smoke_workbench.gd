extends SceneTree

## M6 玩家循环 UI 冒烟测试（headless）
## 1) 场景与脚本可正常构建、神灵窗口节点被创建且 idle 时隐藏
## 2) 推进到月末暂停后窗口开放并可见、可投放库/地图格/人物下拉有数据
## 3) 提交投物神谕后 pending +1、再推进一月窗口关闭并隐藏

var _inst: Control

func _init() -> void:
	var packed := load("res://src/ui/scenes/m1_workbench.tscn")
	if packed == null:
		push_error("SMOKE_FAIL: 场景加载失败")
		quit(1)
		return
	_inst = packed.instantiate()
	root.add_child(_inst)
	call_deferred("_run")

func _run() -> void:
	var failures: PackedStringArray = []
	if _inst == null:
		push_error("SMOKE_FAIL: 工作台未实例化")
		quit(1)
		return
	if _inst._divine_window == null:
		failures.append("神灵窗口节点未创建")
	if _inst._divine_window != null and _inst._divine_window.visible:
		failures.append("idle 时窗口不应可见")
	if not _inst._session.is_initialized():
		failures.append("世界未初始化")

	# 同步推进到月末暂停
	var rc: RefCounted = _inst._run_controller
	rc.run_to_next_month_boundary()
	_inst._refresh_divine_window()

	if not _inst._session.is_divine_window_open():
		failures.append("月末后神灵窗口未开放")
	if _inst._divine_window != null and not _inst._divine_window.visible:
		failures.append("月末后神灵窗口未可见")

	var lib: Array = _inst._session.get_droppable_item_library()
	var map: RefCounted = _inst._session.get_map_overview()
	if lib.is_empty():
		failures.append("可投放物品库为空")
	if map.cells.is_empty():
		failures.append("地图格为空")
	if _inst._divine_item.item_count == 0:
		failures.append("物品下拉未填充")
	if _inst._divine_cell.item_count == 0:
		failures.append("地图格下拉未填充")
	if _inst._divine_character.item_count == 0:
		failures.append("人物下拉未填充（应排除死亡）")

	var before: int = _inst._session.get_pending_divine_commands().size()
	var res = _inst._session.submit_divine_intervention(&"drop_item", {
		"item_definition_id": String(lib[0]["item_definition_id"]),
		"target_cell_runtime_id": int(map.cells[0].runtime_id),
	})
	if not res.is_accepted():
		failures.append("投物神谕被拒绝：%s" % res.validation.result_code)
	if _inst._session.get_pending_divine_commands().size() != before + 1:
		failures.append("提交后 pending 命令数未 +1")
	_inst._refresh_divine_window()
	if _inst._divine_pending.item_count < 1 or _inst._divine_pending.get_item_text(0).begins_with("（暂无"):
		failures.append("待生效列表未显示新神谕")

	# 单步进入下月（消费神谕、离开窗口）
	rc.step_one_phase()
	_inst._refresh_divine_window()
	if _inst._session.is_divine_window_open():
		failures.append("进入下月后神灵窗口仍开放")
	if _inst._divine_window != null and _inst._divine_window.visible:
		failures.append("进入下月后神灵窗口仍可见")
	if not _inst._session.get_pending_divine_commands().is_empty():
		failures.append("进入下月后待生效神谕未消费清空")

	if not failures.is_empty():
		for f: String in failures:
			push_error("SMOKE_FAIL: " + f)
		quit(1)
		return
	print("WORKBENCH_SMOKE_ALL_PASS")
	quit()
