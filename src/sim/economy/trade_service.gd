class_name TradeService
extends RefCounted

const ASSET_TRANSFER_SCRIPT := preload("res://src/sim/economy/asset_transfer_service.gd")

var _assets: RefCounted
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	_assets = ASSET_TRANSFER_SCRIPT.new(catalog)
	_errors.append_array(_assets.get_errors())


func get_errors() -> Array[String]:
	return _errors.duplicate()


func create_offer(world_state: WorldState, seller_character_runtime_id: int, buyer_character_runtime_id: int, item_runtime_id: int, item_quantity: int, spirit_stone_price: int, duration_ticks: int) -> Dictionary:
	var seller: Variant = world_state.characters.get_character(seller_character_runtime_id)
	var buyer: Variant = world_state.characters.get_character(buyer_character_runtime_id)
	var item: Variant = world_state.items.get_item(item_runtime_id)
	if seller == null or buyer == null or seller.life_state != &"alive" or buyer.life_state != &"alive":
		return _rejected("trade_party_invalid")
	if item == null or item.owner_character_runtime_id != seller.runtime_id or item.claimant_kind != &"character" or item.claimant_runtime_id != seller.runtime_id or item.reserved_trade_runtime_id > 0 or item.reserved_job_runtime_id > 0:
		return _rejected("seller_does_not_control_item")
	if item_quantity <= 0 or item_quantity > item.quantity or spirit_stone_price <= 0 or duration_ticks <= 0:
		return _rejected("trade_terms_invalid")
	var offer_runtime_id := world_state.allocate_runtime_id()
	item.reserved_trade_runtime_id = offer_runtime_id
	world_state.trade_offers.append({
		"buyer_character_runtime_id": buyer.runtime_id,
		"closed_sim_tick": -1,
		"created_sim_tick": world_state.absolute_sim_tick,
		"expires_sim_tick": world_state.absolute_sim_tick + duration_ticks,
		"item_quantity": item_quantity,
		"item_runtime_id": item.runtime_id,
		"result_code": "trade_offer_open",
		"runtime_id": offer_runtime_id,
		"seller_character_runtime_id": seller.runtime_id,
		"spirit_stone_price": spirit_stone_price,
		"status": "open",
	})
	return {"accepted": true, "errors": [] as Array[String], "trade_runtime_id": offer_runtime_id}


func accept_offer(world_state: WorldState, trade_runtime_id: int, buyer_character_runtime_id: int) -> Dictionary:
	var offer: Dictionary = _find_offer(world_state, trade_runtime_id)
	if offer.is_empty() or String(offer.get("status", "")) != "open" or int(offer.get("buyer_character_runtime_id", 0)) != buyer_character_runtime_id:
		return _rejected("trade_offer_unavailable")
	if world_state.absolute_sim_tick > int(offer["expires_sim_tick"]):
		expire_offer(world_state, trade_runtime_id)
		return _rejected("trade_offer_expired")
	var seller: Variant = world_state.characters.get_character(int(offer["seller_character_runtime_id"]))
	var buyer: Variant = world_state.characters.get_character(buyer_character_runtime_id)
	if seller == null or buyer == null or seller.location_runtime_id != buyer.location_runtime_id:
		return _rejected("trade_parties_not_colocated")
	var sale_item: Variant = world_state.items.get_item(int(offer["item_runtime_id"]))
	if sale_item == null or sale_item.owner_character_runtime_id != seller.runtime_id or sale_item.reserved_trade_runtime_id != trade_runtime_id:
		return _rejected("reserved_sale_item_missing")
	var payment: Variant = _payment_stack(world_state, buyer.runtime_id, int(offer["spirit_stone_price"]))
	if payment == null:
		return _rejected("buyer_spirit_stones_insufficient")
	var transferred_sale: Variant = sale_item
	if int(offer["item_quantity"]) < sale_item.quantity:
		sale_item.reserved_trade_runtime_id = 0
		var split_result: Dictionary = _assets.split_stack(world_state, sale_item.runtime_id, int(offer["item_quantity"]))
		if not bool(split_result.get("accepted", false)):
			sale_item.reserved_trade_runtime_id = trade_runtime_id
			return _rejected("sale_stack_split_failed")
		transferred_sale = world_state.items.get_item(int(split_result["item_runtime_id"]))
		transferred_sale.reserved_trade_runtime_id = trade_runtime_id
	var transferred_payment: Variant = payment
	if int(offer["spirit_stone_price"]) < payment.quantity:
		var split_payment: Dictionary = _assets.split_stack(world_state, payment.runtime_id, int(offer["spirit_stone_price"]))
		if not bool(split_payment.get("accepted", false)):
			return _rejected("payment_stack_split_failed")
		transferred_payment = world_state.items.get_item(int(split_payment["item_runtime_id"]))
	transferred_payment.reserved_trade_runtime_id = trade_runtime_id
	var sale_result: Dictionary = _assets.transfer_reserved_trade_item(world_state, transferred_sale.runtime_id, trade_runtime_id, &"character", buyer.runtime_id, &"character", buyer.runtime_id)
	var payment_result: Dictionary = _assets.transfer_reserved_trade_item(world_state, transferred_payment.runtime_id, trade_runtime_id, &"character", seller.runtime_id, &"character", seller.runtime_id)
	if not bool(sale_result.get("accepted", false)) or not bool(payment_result.get("accepted", false)):
		return _rejected("atomic_trade_transfer_failed")
	offer["status"] = "completed"
	offer["closed_sim_tick"] = world_state.absolute_sim_tick
	offer["result_code"] = "trade_assets_exchanged"
	return {"accepted": true, "errors": [] as Array[String], "trade_runtime_id": trade_runtime_id}


func expire_offer(world_state: WorldState, trade_runtime_id: int) -> bool:
	var offer: Dictionary = _find_offer(world_state, trade_runtime_id)
	if offer.is_empty() or String(offer.get("status", "")) != "open":
		return false
	var item: Variant = world_state.items.get_item(int(offer["item_runtime_id"]))
	if item != null and item.reserved_trade_runtime_id == trade_runtime_id:
		item.reserved_trade_runtime_id = 0
	offer["status"] = "expired"
	offer["closed_sim_tick"] = world_state.absolute_sim_tick
	offer["result_code"] = "trade_offer_expired"
	return true


func expire_due_offers(world_state: WorldState) -> void:
	for offer: Dictionary in world_state.trade_offers:
		if String(offer.get("status", "")) == "open" and world_state.absolute_sim_tick > int(offer.get("expires_sim_tick", -1)):
			expire_offer(world_state, int(offer["runtime_id"]))


func _payment_stack(world_state: WorldState, character_runtime_id: int, price: int) -> Variant:
	# 单堆须足价（accept_offer 的 split 语义依赖单堆）；灵石堆已由掉落入包合并累积。
	for item: Variant in world_state.items.get_items_owned_by(character_runtime_id):
		if item.definition_id == &"item_spirit_stone" and item.quantity >= price and item.reserved_trade_runtime_id == 0 and item.reserved_job_runtime_id == 0:
			return item
	return null


func _find_offer(world_state: WorldState, runtime_id: int) -> Dictionary:
	for offer: Dictionary in world_state.trade_offers:
		if int(offer.get("runtime_id", 0)) == runtime_id:
			return offer
	return {}


func _rejected(reason: String) -> Dictionary:
	return {"accepted": false, "errors": [] as Array[String], "reason_code": reason, "trade_runtime_id": 0}
