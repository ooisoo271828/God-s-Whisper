class_name PerceptibleTraceState
extends RefCounted

# 批次5 / 5E：可感知点——战斗痕迹、死亡异象、重要物品气息的统一信号载体。
# 客观信号（场地/尸体/异象/气息）与人物认知（InfoItem）分层：察觉与解释是两个独立阶段。

const ALLOWED_TRACE_KINDS: Array[StringName] = [&"combat_trace", &"death_omen", &"item_scent"]
const ALLOWED_CARRIER_KINDS: Array[StringName] = [&"location", &"character", &"item"]

var runtime_id: int = 0
var trace_kind: StringName = &"combat_trace"
var location_runtime_id: int = 0
var carrier_kind: StringName = &"location"
var carrier_runtime_id: int = 0
var signature: StringName = &""  # 关联的道途/技能/物品签名（客观真实数据，观察者不可直接读完整签名）
var strength: int = 0            # 信号强度（衰减用）
var created_sim_tick: int = 0
var expires_sim_tick: int = -1
var source_event_id: int = 0
var summary: String = ""


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or location_runtime_id <= 0:
		errors.append("%s感知点身份或位置非法。" % context)
	if not ALLOWED_TRACE_KINDS.has(trace_kind) or not ALLOWED_CARRIER_KINDS.has(carrier_kind):
		errors.append("%s感知点类型或载体非法。" % context)
	if signature.is_empty() or strength <= 0:
		errors.append("%s感知点签名或强度非法。" % context)
	if created_sim_tick < 0 or expires_sim_tick < created_sim_tick:
		errors.append("%s感知点创建或过期时刻非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"carrier_kind": String(carrier_kind),
		"carrier_runtime_id": carrier_runtime_id,
		"created_sim_tick": created_sim_tick,
		"expires_sim_tick": expires_sim_tick,
		"location_runtime_id": location_runtime_id,
		"runtime_id": runtime_id,
		"signature": String(signature),
		"source_event_id": source_event_id,
		"strength": strength,
		"summary": summary,
		"trace_kind": String(trace_kind),
	}
