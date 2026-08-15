extends SceneTree

## 批次A语法检查：加载所有改动脚本，报告解析错误。

const SCRIPTS := [
	"res://src/sim/bootstrap/world_bootstrap_service.gd",
	"res://src/sim/config/m1_scenario_validator.gd",
	"res://src/sim/systems/phases/character_planning_system.gd",
	"res://src/sim/systems/phases/interaction_resolver.gd",
	"res://src/sim/systems/phases/job_scheduler.gd",
	"res://src/sim/state/characters/character_job_state.gd",
	"res://src/sim/characters/cultivation_progression_service.gd",
	"res://src/sim/planning/strategy_candidate_provider.gd",
	"res://src/sim/planning/slot_gap_evaluator.gd",
	"res://src/sim/planning/strategy_legality_filter.gd",
	"res://src/sim/planning/strategy_domain_scorer.gd",
]

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var bad := 0
	for path: String in SCRIPTS:
		var res: Variant = ResourceLoader.load(path, "GDScript", ResourceLoader.CACHE_MODE_IGNORE)
		if res == null:
			print("LOAD_FAIL ", path)
			bad += 1
		else:
			print("LOAD_OK   ", path)
	print("CHK_DONE bad=", bad)
	quit(0 if bad == 0 else 1)
