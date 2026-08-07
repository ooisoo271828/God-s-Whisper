class_name OrganizationShopListingState
extends RefCounted

# 批次4 / 4B：宗门商店条目——组织把真实库存上架，成员用点券购买（回笼端）。
# 每个条目引用一件真实库存物品（不可复制物品）；可堆叠物品按数量售卖。
# 状态流：active -> completed（购买成交）/ withdrawn（撤架）/ expired（到期）。

const ALLOWED_STATUSES: Array[StringName] = [&"active", &"completed", &"withdrawn", &"expired"]

var runtime_id: int = 0
var organization_runtime_id: int = 0
var item_runtime_id: int = 0
var item_quantity: int = 1
var token_price: int = 0
var listing_character_runtime_id: int = 0  # 上架人（组织管理者）
var source_code: StringName = &""  # 上架来源（如 &"organization_inventory"）
var created_sim_tick: int = 0
var expires_sim_tick: int = -1
var closed_sim_tick: int = -1
var status: StringName = &"active"
var revision: int = 1
var last_result_code: StringName = &""
var buyer_character_runtime_id: int = 0  # 成交买家（completed 后有效）


func is_open() -> bool:
	return status == &"active"


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or organization_runtime_id <= 0 or item_runtime_id <= 0:
		errors.append("%s商店条目身份、宗门或物品非法。" % context)
	if item_quantity <= 0 or token_price <= 0:
		errors.append("%s商店条目数量或定价非法。" % context)
	if listing_character_runtime_id <= 0 or source_code.is_empty():
		errors.append("%s商店条目必须引用上架人与来源。" % context)
	if created_sim_tick < 0 or expires_sim_tick < created_sim_tick:
		errors.append("%s商店条目创建或到期时刻非法。" % context)
	if not ALLOWED_STATUSES.has(status) or revision <= 0:
		errors.append("%s商店条目状态或修订号非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"buyer_character_runtime_id": buyer_character_runtime_id,
		"closed_sim_tick": closed_sim_tick,
		"created_sim_tick": created_sim_tick,
		"expires_sim_tick": expires_sim_tick,
		"item_quantity": item_quantity,
		"item_runtime_id": item_runtime_id,
		"last_result_code": String(last_result_code),
		"listing_character_runtime_id": listing_character_runtime_id,
		"organization_runtime_id": organization_runtime_id,
		"revision": revision,
		"runtime_id": runtime_id,
		"source_code": String(source_code),
		"status": String(status),
		"token_price": token_price,
	}
