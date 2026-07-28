extends SceneTree

const CATALOG_PATH: String = "res://tests/scenarios/m2_acceptance_catalog.json"


func _init() -> void:
	call_deferred("_run_acceptance")


func _run_acceptance() -> void:
	var file := FileAccess.open(CATALOG_PATH, FileAccess.READ)
	if file == null:
		push_error("无法读取M2验收场景目录：%s" % CATALOG_PATH)
		quit(2)
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary or not parsed.get("scenarios") is Array:
		push_error("M2验收场景目录格式无效。")
		quit(2)
		return
	var scenarios: Array = parsed["scenarios"]
	var suite_paths: Array[String] = []
	print("M2_ACCEPTANCE A-H")
	for raw_scenario: Variant in scenarios:
		var scenario: Dictionary = raw_scenario
		print("  %s %s：%s" % [scenario.get("id", "?"), scenario.get("display_name", "-"), scenario.get("evidence", "-")])
		var suite_path := String(scenario.get("test_suite", ""))
		if not suite_paths.has(suite_path):
			suite_paths.append(suite_path)
	var failures: Array[String] = []
	for suite_path: String in suite_paths:
		var suite_script := load(suite_path) as Script
		if suite_script == null:
			failures.append("无法加载验收套件：%s" % suite_path)
			continue
		var suite: RefCounted = suite_script.new()
		for failure: String in suite.run():
			failures.append("%s: %s" % [suite_path, failure])
	if failures.is_empty():
		print("PASS: M2 acceptance scenarios A-H (%d shared rule suites)." % suite_paths.size())
		quit(0)
		return
	for failure: String in failures:
		push_error(failure)
	print("FAIL: %d M2 acceptance failure(s)." % failures.size())
	quit(1)
