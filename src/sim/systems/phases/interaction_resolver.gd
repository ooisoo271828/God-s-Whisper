class_name InteractionResolver
extends RefCounted

const TRADE_SCRIPT := preload("res://src/sim/economy/trade_service.gd")

var _trades: RefCounted


func _init(catalog: ConfigCatalog = null) -> void:
	_trades = TRADE_SCRIPT.new(catalog)


func execute(world_state: WorldState) -> Array[String]:
	var errors: Array[String] = _trades.get_errors()
	if errors.is_empty():
		_trades.expire_due_offers(world_state)
	return errors
