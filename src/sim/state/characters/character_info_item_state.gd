class_name CharacterInfoItemState
extends RefCounted

# 批次5 / 5B：人物 InfoItem 权威结构——角色对世界事实的"信息主张"。
# 客观事实（事件/物品状态）与人物 InfoItem 分层：不同角色对同一事实可有不同精度/偏差，但不改变客观事实。
# 生命周期（5C）：按价值层配置寿命，同合并键（kind+subject+topic）替换/刷新（寿命继承：不因合并重置新鲜度）。

const MONTH_TICKS: int = 30 * 1440
const VALUE_LIFETIME_MONTHS := {
	&"negligible": 3,   # 极低价值：3 个月（琐碎传闻）
	&"low": 6,          # 低价值：6 个月（一般传闻）
	&"medium": 30,      # 中价值：2.5 年（打听获得/一般情报）
	&"high": 120,       # 高价值：10 年（异象识别/重要持有）
	&"extreme": 480,    # 极高价值：40 年（罕见异象/重大发现）
}
const ALLOWED_KINDS: Array[StringName] = [&"rumor", &"trace", &"omen", &"scent", &"intel"]
const ALLOWED_VALUE_TIERS: Array[StringName] = [&"negligible", &"low", &"medium", &"high", &"extreme"]
const ALLOWED_PRECISIONS: Array[StringName] = [&"vague", &"detected", &"identified"]

var runtime_id: int = 0
var character_runtime_id: int = 0
var kind: StringName = &"rumor"          # rumor/trace/omen/scent/intel
var subject_runtime_id: int = 0          # 主体：关于谁/哪里（角色/地点运行 ID）
var object_runtime_id: int = 0           # 客体：关联物品/技能/事实对象（0 = 无）
var topic: StringName = &""              # 主题（事件类型、物品类别等）
var value_tier: StringName = &"low"      # 价值层（决定寿命）
var precision: StringName = &"vague"     # 叙述精度：vague 模糊 / detected 察觉 / identified 识别
var summary: String = ""                 # 可行动性文本
var merge_key: String = ""               # 合并键 = kind:subject:topic（结构化，不做语义理解）
var source_code: StringName = &""        # 来源（rumor_field/combat_trace/death_omen/item_scent/study...）
var acquired_sim_tick: int = 0
var expires_sim_tick: int = -1
var read_by_decision: bool = false       # 5G：是否已被决策消费（活性跟踪，长期未消费触发警告）


static func lifetime_ticks(tier: StringName) -> int:
	return int(VALUE_LIFETIME_MONTHS.get(tier, 6)) * MONTH_TICKS


func validate(context: String) -> Array[String]:
	var errors: Array[String] = []
	if runtime_id <= 0 or character_runtime_id <= 0:
		errors.append("%sInfoItem身份或人物非法。" % context)
	if not ALLOWED_KINDS.has(kind) or not ALLOWED_VALUE_TIERS.has(value_tier) or not ALLOWED_PRECISIONS.has(precision):
		errors.append("%sInfoItem类型、价值层或精度非法。" % context)
	if merge_key.is_empty() or source_code.is_empty():
		errors.append("%sInfoItem合并键或来源不得为空。" % context)
	if subject_runtime_id < 0 or object_runtime_id < 0:
		errors.append("%sInfoItem主体或客体引用非法。" % context)
	if acquired_sim_tick < 0 or expires_sim_tick < acquired_sim_tick:
		errors.append("%sInfoItem获取或过期时刻非法。" % context)
	return errors


func to_canonical_dict() -> Dictionary:
	return {
		"acquired_sim_tick": acquired_sim_tick,
		"character_runtime_id": character_runtime_id,
		"expires_sim_tick": expires_sim_tick,
		"kind": String(kind),
		"merge_key": merge_key,
		"object_runtime_id": object_runtime_id,
		"precision": String(precision),
		"read_by_decision": read_by_decision,
		"runtime_id": runtime_id,
		"source_code": String(source_code),
		"subject_runtime_id": subject_runtime_id,
		"summary": summary,
		"topic": String(topic),
		"value_tier": String(value_tier),
	}
