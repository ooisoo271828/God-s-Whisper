class_name LunarDateSnapshot
extends RefCounted

const LUNAR_MONTH_NAMES: Array[String] = [
	"", "正月", "二月", "三月", "四月", "五月", "六月",
	"七月", "八月", "九月", "十月", "十一月", "十二月",
]
const LUNAR_DAY_NAMES: Array[String] = [
	"", "初一", "初二", "初三", "初四", "初五", "初六", "初七", "初八", "初九", "初十",
	"十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十",
	"廿一", "廿二", "廿三", "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十",
]

var absolute_sim_tick: int = 0
var jiazi_cycle: int = 1
var year_index: int = 0
var ganzhi: String = ""
var month_sequence: int = 0
var lunar_month: int = 0
var is_leap_month: bool = false
var lunar_day: int = 1
var month_day_count: int = 29
var hour: int = 0
var minute: int = 0
var shichen: String = "子"


func get_month_name() -> String:
	if lunar_month < 1 or lunar_month >= LUNAR_MONTH_NAMES.size():
		return "未知月"
	return ("闰" if is_leap_month else "") + LUNAR_MONTH_NAMES[lunar_month]


func get_day_name() -> String:
	if lunar_day < 1 or lunar_day >= LUNAR_DAY_NAMES.size():
		return "未知日"
	return LUNAR_DAY_NAMES[lunar_day]


func format_display() -> String:
	return "第%d甲子 %s年 %s%s %s时 %02d分" % [
		jiazi_cycle,
		ganzhi,
		get_month_name(),
		get_day_name(),
		shichen,
		minute,
	]
