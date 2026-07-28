extends RefCounted

const WORKBENCH_PATH: String = "res://src/ui/scenes/m1_workbench.tscn"


func run() -> Array[String]:
	var failures: Array[String] = []
	_expect_equal(failures, ProjectSettings.get_setting("application/run/main_scene"), WORKBENCH_PATH, "项目主场景应指向M1工作台。")
	var packed := load(WORKBENCH_PATH) as PackedScene
	if packed == null:
		return ["M1工作台场景应能加载。"]
	var root := packed.instantiate()
	if root == null:
		return ["M1工作台场景应能实例化。"]
	var scene_tree := Engine.get_main_loop() as SceneTree
	scene_tree.root.add_child(root)
	for node_name: String in [
		"MapGrid", "DataTabs", "人物", "宗门", "地点列表", "格内人物",
		"DetailView", "LogView", "MonthSummary", "ErrorMessage",
		"RunButton", "PauseButton", "StepButton", "MonthButton", "SpeedSelect",
		"SaveButton", "LoadButton",
		"ObservationTabs", "WorldEventMonths", "WorldEventView",
		"CharacterHistoryMonths", "CharacterHistoryView", "CharacterHistoryLabel",
	]:
		if root.find_child(node_name, true, false) == null:
			failures.append("M1工作台缺少节点：%s。" % node_name)
	var map_grid := root.find_child("MapGrid", true, false) as GridContainer
	if map_grid != null:
		_expect_equal(failures, map_grid.columns, 8, "地图容器必须固定为8列。")
		_expect_equal(failures, map_grid.get_child_count(), 64, "初始化后地图应生成64个可交互格子。")
		if map_grid.get_child_count() > 1:
			var clicked_button := map_grid.get_child(1) as Button
			clicked_button.pressed.emit()
			if not clicked_button.is_queued_for_deletion():
				failures.append("地图点击刷新应延迟释放正在发射信号的旧按钮。")
			_expect_equal(failures, map_grid.get_child_count(), 64, "地图点击刷新后仍应生成64个格子。")
	var detail := root.find_child("DetailView", true, false) as RichTextLabel
	if detail != null and not detail.bbcode_enabled:
		failures.append("详情面板应启用BBCode格式化。")
	var observation_tabs := root.find_child("ObservationTabs", true, false) as TabContainer
	if observation_tabs != null:
		_expect_equal(failures, observation_tabs.get_tab_count(), 3, "右侧观察区应包含对象详情、世界要闻和人物履历三个页签。")
	var world_events := root.find_child("WorldEventView", true, false) as RichTextLabel
	var character_history := root.find_child("CharacterHistoryView", true, false) as RichTextLabel
	if world_events != null and not world_events.bbcode_enabled:
		failures.append("世界要闻应启用BBCode和人物链接。")
	if character_history != null and not character_history.bbcode_enabled:
		failures.append("人物履历应启用BBCode格式化。")
	root.free()
	return failures


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
