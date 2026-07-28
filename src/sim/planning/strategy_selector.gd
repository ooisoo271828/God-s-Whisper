class_name StrategySelector
extends RefCounted


func select(scored_candidates: Array[Dictionary]) -> Dictionary:
	if scored_candidates.is_empty():
		return {}
	var ordered: Array[Dictionary] = scored_candidates.duplicate(true)
	ordered.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		if int(left["score"]) != int(right["score"]):
			return int(left["score"]) > int(right["score"])
		if int(left["sort_order"]) != int(right["sort_order"]):
			return int(left["sort_order"]) < int(right["sort_order"])
		return String(left["strategy_id"]) < String(right["strategy_id"])
	)
	return ordered[0]
