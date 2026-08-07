class_name OrganizationShopService
extends RefCounted

# 批次4 / 4B-4D：宗门商店与点券回笼。
# 账本闭环：任务完成发行点券（4A）-> 组织把真实库存上架（4B）-> 成员用点券购买（4C，点券销毁）-> 物品真实转移。
# 竞买稳定（4D）：月度购买循环按条目 runtime_id 稳定排序先到先得；失败者不扣券不获物。
# 不变式：购买后点券消失不进任何池；商品引用真实库存（上架即预留，不复制物品）；撤架/过期释放预留。

const PRICE_FILE_ID: StringName = &"shop_token_prices"
const ITEM_DEFINITIONS_FILE_ID: StringName = &"item_definitions"
const ASSET_TRANSFER_SCRIPT := preload("res://src/sim/economy/asset_transfer_service.gd")
const LISTING_SCRIPT := preload("res://src/sim/state/organizations/organization_shop_listing_state.gd")
const LISTING_DURATION_TICKS: int = 6 * 30 * 1440  # 上架 6 个标准月

var _prices: Dictionary = {}  # item_category -> token_price
var _category_by_item: Dictionary = {}  # item_definition_id -> item_category
var _assets: RefCounted
var _errors: Array[String] = []


func _init(catalog: ConfigCatalog) -> void:
	_assets = ASSET_TRANSFER_SCRIPT.new(catalog)
	_errors.append_array(_assets.get_errors())
	if catalog == null:
		_errors.append("宗门商店服务缺少配置目录。")
		return
	for row: Dictionary in catalog.get_csv_rows(PRICE_FILE_ID):
		_prices[StringName(row["item_category"])] = int(row["token_price"])
	for row: Dictionary in catalog.get_csv_rows(ITEM_DEFINITIONS_FILE_ID):
		_category_by_item[StringName(row["item_id"])] = StringName(String(row.get("item_category", "")))


func get_errors() -> Array[String]:
	return _errors.duplicate()


# 月度流程（组织）：到期清理 -> 上架新库存 -> 成员购买（竞买稳定）
func process_organization_month(world_state: WorldState, organization: Variant) -> Dictionary:
	var event_specs: Array[Dictionary] = []
	var errors: Array[String] = []
	expire_due_listings(world_state, organization)
	var list_result := list_organization_items(world_state, organization)
	errors.append_array(list_result.get("errors", []))
	event_specs.append_array(list_result.get("event_specs", []))
	var buy_result := _members_purchase(world_state, organization)
	errors.append_array(buy_result.get("errors", []))
	event_specs.append_array(buy_result.get("event_specs", []))
	return {"errors": errors, "event_specs": event_specs}


# 4B：上架——扫描组织库存（claimant=organization、未预留、品类有价、无重复活动条目）建条目；上架即预留物品。
func list_organization_items(world_state: WorldState, organization: Variant) -> Dictionary:
	var event_specs: Array[Dictionary] = []
	var created_ids: Array[int] = []
	for item: Variant in world_state.items.get_items_at_location(organization.base_location_runtime_id):
		if item.claimant_kind != &"organization" or item.claimant_runtime_id != organization.runtime_id:
			continue
		if item.reserved_trade_runtime_id > 0 or item.reserved_job_runtime_id > 0:
			continue
		var price: int = _price_for_item(item)
		if price <= 0:
			continue
		if _has_open_listing_for_item(organization, int(item.runtime_id)):
			continue
		var listing: Variant = LISTING_SCRIPT.new()
		listing.runtime_id = world_state.allocate_runtime_id()
		listing.organization_runtime_id = organization.runtime_id
		listing.item_runtime_id = int(item.runtime_id)
		listing.item_quantity = int(item.quantity)
		listing.token_price = price
		listing.listing_character_runtime_id = organization.manager_character_runtime_id
		listing.source_code = &"organization_inventory"
		listing.created_sim_tick = world_state.absolute_sim_tick
		listing.expires_sim_tick = world_state.absolute_sim_tick + LISTING_DURATION_TICKS
		listing.status = &"active"
		listing.revision = 1
		listing.last_result_code = &"listing_created"
		if not world_state.organizations.add_shop_listing(organization.runtime_id, listing):
			continue
		item.reserved_trade_runtime_id = listing.runtime_id
		created_ids.append(listing.runtime_id)
		event_specs.append(_listing_event_spec(&"organization_shop_listing_created", int(listing.runtime_id), organization.runtime_id, price, int(item.runtime_id), &"listing_created"))
	return {"created_listing_ids": created_ids, "errors": [] as Array[String], "event_specs": event_specs}


# 4C：购买事务（原子）——资格/余额/库存/预留/转移/点券销毁。
func purchase(world_state: WorldState, organization: Variant, listing_runtime_id: int, buyer_character_runtime_id: int) -> Dictionary:
	var listing: Variant = world_state.organizations.get_shop_listing(listing_runtime_id)
	if listing == null or listing.organization_runtime_id != organization.runtime_id or listing.status != &"active":
		return _rejected("listing_unavailable")
	if world_state.absolute_sim_tick > int(listing.expires_sim_tick):
		_withdraw_listing(world_state, listing, &"expired")
		return _rejected("listing_expired")
	var buyer: Variant = world_state.characters.get_character(buyer_character_runtime_id)
	if buyer == null or buyer.life_state != &"alive" or buyer.organization_runtime_id != organization.runtime_id:
		return _rejected("buyer_not_eligible_member")
	if int(buyer.cultivation_state.token_units) < int(listing.token_price):
		return _rejected("buyer_tokens_insufficient")
	var item: Variant = world_state.items.get_item(int(listing.item_runtime_id))
	if item == null or int(item.reserved_trade_runtime_id) != listing_runtime_id:
		return _rejected("listing_item_missing_or_unreserved")
	var transfer: Dictionary = _assets.transfer_reserved_trade_item(
		world_state, int(item.runtime_id), listing_runtime_id,
		&"character", buyer.runtime_id, &"character", buyer.runtime_id)
	if not bool(transfer.get("accepted", false)):
		return _rejected("shop_item_transfer_failed")
	# 点券销毁：扣买家余额，不进宗门资源池（8.3）
	buyer.cultivation_state.token_units = int(buyer.cultivation_state.token_units) - int(listing.token_price)
	listing.status = &"completed"
	listing.closed_sim_tick = world_state.absolute_sim_tick
	listing.buyer_character_runtime_id = buyer.runtime_id
	listing.last_result_code = &"listing_purchase_completed"
	listing.revision += 1
	return {
		"accepted": true,
		"buyer_character_runtime_id": buyer.runtime_id,
		"errors": [] as Array[String],
		"event_specs": [_listing_event_spec(&"organization_shop_purchase_completed", listing_runtime_id, organization.runtime_id, int(listing.token_price), int(item.runtime_id), &"purchase_completed")],
		"listing_runtime_id": listing_runtime_id,
	}


func expire_due_listings(world_state: WorldState, organization: Variant) -> void:
	for listing: Variant in organization.shop_listings:
		if listing.status == &"active" and world_state.absolute_sim_tick > int(listing.expires_sim_tick):
			_withdraw_listing(world_state, listing, &"expired")


# 撤架/到期：释放物品预留，条目终态。
func _withdraw_listing(world_state: WorldState, listing: Variant, status: StringName) -> void:
	var item: Variant = world_state.items.get_item(int(listing.item_runtime_id))
	if item != null and int(item.reserved_trade_runtime_id) == int(listing.runtime_id):
		item.reserved_trade_runtime_id = 0
	listing.status = status
	listing.closed_sim_tick = world_state.absolute_sim_tick
	listing.last_result_code = &"listing_%s" % String(status)
	listing.revision += 1


# 4D：竞买稳定——条目按 runtime_id 稳定排序，先到先得；每条目由点券足够且空闲的成员（runtime_id 最小）购买。
func _members_purchase(world_state: WorldState, organization: Variant) -> Dictionary:
	var event_specs: Array[Dictionary] = []
	var listings: Array = organization.shop_listings.duplicate()
	listings.sort_custom(func(a: Variant, b: Variant) -> bool: return int(a.runtime_id) < int(b.runtime_id))
	for listing: Variant in listings:
		if listing.status != &"active":
			continue
		var buyer_id := _best_buyer(world_state, organization, int(listing.token_price))
		if buyer_id <= 0:
			continue
		var result: Dictionary = purchase(world_state, organization, int(listing.runtime_id), buyer_id)
		event_specs.append_array(result.get("event_specs", []))
	return {"errors": [] as Array[String], "event_specs": event_specs}


func _best_buyer(world_state: WorldState, organization: Variant, price: int) -> int:
	var member_ids: Array[int] = organization.member_character_runtime_ids.duplicate()
	member_ids.sort()
	for mid: int in member_ids:
		var ch: Variant = world_state.characters.get_character(mid)
		if ch != null and ch.life_state == &"alive" and int(ch.cultivation_state.token_units) >= price and ch.decision_state.foreground_job_runtime_id <= 0:
			return mid
	return 0


func _has_open_listing_for_item(organization: Variant, item_runtime_id: int) -> bool:
	for listing: Variant in organization.shop_listings:
		if listing.status == &"active" and int(listing.item_runtime_id) == item_runtime_id:
			return true
	return false


func _price_for_item(item: Variant) -> int:
	var category: StringName = StringName(_category_by_item.get(item.definition_id, &""))
	return int(_prices.get(category, 0))


func _rejected(reason: String) -> Dictionary:
	return {"accepted": false, "errors": [] as Array[String], "listing_runtime_id": 0, "reason_code": reason}


func _listing_event_spec(event_type: StringName, listing_runtime_id: int, organization_runtime_id: int, token_amount: int, item_runtime_id: int, result_code: StringName) -> Dictionary:
	return {
		"actor_ids": [organization_runtime_id],
		"event_type": event_type,
		"payload": {"item_runtime_id": item_runtime_id, "listing_runtime_id": listing_runtime_id, "organization_runtime_id": organization_runtime_id, "token_amount": token_amount},
		"priority": 44,
		"result_code": result_code,
		"target_ids": [organization_runtime_id, listing_runtime_id],
	}
