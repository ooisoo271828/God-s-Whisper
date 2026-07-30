extends RefCounted

const BOOTSTRAP_SCRIPT := preload("res://src/sim/bootstrap/world_bootstrap_service.gd")
const ITEM_SCRIPT := preload("res://src/sim/state/items/world_item_state.gd")
const ASSET_SCRIPT := preload("res://src/sim/economy/asset_transfer_service.gd")
const TRADE_SCRIPT := preload("res://src/sim/economy/trade_service.gd")


func run() -> Array[String]:
	var failures: Array[String] = []
	var config_result := ConfigService.new().load_default_manifest()
	if not config_result.is_success():
		return ["M4.3配置加载失败。"]
	var catalog: ConfigCatalog = config_result.catalog
	var world := WorldState.new()
	world.initialize(4303, catalog.data_version, catalog.manifest_hash)
	var errors: Array[String] = BOOTSTRAP_SCRIPT.new().bootstrap(world, catalog)
	if not errors.is_empty():
		return ["M4.3建局失败：%s" % " | ".join(errors)]
	var ids: Array[int] = world.characters.get_runtime_ids()
	var seller: Variant = world.characters.get_character(ids[0])
	var buyer: Variant = world.characters.get_character(ids[1])
	buyer.location_runtime_id = seller.location_runtime_id
	var sale_item_data: Dictionary = world.items.to_canonical_array()[0]
	var sale_item: Variant = world.items.get_item(int(sale_item_data["runtime_id"]))
	var assets: RefCounted = ASSET_SCRIPT.new(catalog)
	var transfer: Dictionary = assets.transfer_custody(world, sale_item.runtime_id, &"character", seller.runtime_id, &"character", seller.runtime_id)
	_expect_true(failures, bool(transfer.get("accepted", false)), "卖方必须能取得待售物品的保管与权利。")
	var payment := ITEM_SCRIPT.new()
	payment.runtime_id = world.allocate_runtime_id()
	payment.definition_id = &"item_spirit_stone"
	payment.quantity = 20
	payment.owner_character_runtime_id = buyer.runtime_id
	payment.claimant_kind = &"character"
	payment.claimant_runtime_id = buyer.runtime_id
	payment.is_stackable = true
	payment.max_stack = 9999
	payment.created_sim_tick = world.absolute_sim_tick
	_expect_true(failures, world.items.add(payment), "买方灵石堆必须进入权威物品集合。")
	var trade: RefCounted = TRADE_SCRIPT.new(catalog)
	var offer: Dictionary = trade.create_offer(world, seller.runtime_id, buyer.runtime_id, sale_item.runtime_id, 1, 7, 1440)
	_expect_true(failures, bool(offer.get("accepted", false)), "合法交易报价必须创建并独占待售物。")
	var accepted: Dictionary = trade.accept_offer(world, int(offer.get("trade_runtime_id", 0)), buyer.runtime_id)
	_expect_true(failures, bool(accepted.get("accepted", false)), "同地点且支付充足时交易必须原子完成。")
	_expect_equal(failures, sale_item.owner_character_runtime_id, buyer.runtime_id, "成交物品必须归买方保管。")
	var seller_stones := 0
	for item: Variant in world.items.get_items_owned_by(seller.runtime_id):
		if item.definition_id == &"item_spirit_stone":
			seller_stones += item.quantity
	_expect_equal(failures, seller_stones, 7, "卖方必须收到精确成交价灵石。")
	_expect_equal(failures, String(world.trade_offers[0]["status"]), "completed", "报价必须进入完成状态。")
	_expect_true(failures, world.items.validate(world).is_empty(), "成交后物品保管、权利与堆叠约束必须闭合。")
	return failures


func _expect_true(failures: Array[String], value: bool, message: String) -> void:
	if not value:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
