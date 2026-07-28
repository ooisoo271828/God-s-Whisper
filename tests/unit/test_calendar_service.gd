extends RefCounted


func run() -> Array[String]:
	var failures: Array[String] = []
	var calendar := CalendarService.new()
	var load_errors := calendar.load_default_tables()
	if not load_errors.is_empty():
		failures.append("默认历法表应通过加载校验：%s" % " | ".join(load_errors))
		return failures

	_expect_equal(failures, calendar.get_year_count(), 60, "历法必须包含60个干支年。")
	_expect_equal(failures, calendar.get_month_count(), 742, "选定年表必须包含742个农历月。")
	_expect_equal(failures, calendar.get_cycle_day_count(), 21912, "选定年表必须包含21912天。")

	var epoch := calendar.date_from_sim_tick(0)
	_expect_not_null(failures, epoch, "SimTick 0必须可转换。")
	if epoch != null:
		_expect_equal(failures, epoch.jiazi_cycle, 1, "SimTick 0应位于第一甲子。")
		_expect_equal(failures, epoch.ganzhi, "甲子", "SimTick 0应为甲子年。")
		_expect_equal(failures, epoch.lunar_month, 1, "SimTick 0应为正月。")
		_expect_equal(failures, epoch.lunar_day, 1, "SimTick 0应为初一。")
		_expect_equal(failures, epoch.shichen, "子", "午夜应显示子时。")

	var before_midnight := calendar.date_from_sim_tick(1439)
	var after_midnight := calendar.date_from_sim_tick(1440)
	if before_midnight != null and after_midnight != null:
		_expect_equal(failures, before_midnight.lunar_day, 1, "23:59仍应位于初一。")
		_expect_equal(failures, after_midnight.lunar_day, 2, "午夜应切换至初二。")
		_expect_equal(failures, before_midnight.shichen, "子", "23:59应显示子时。")

	var leap_ten_tick := calendar.sim_tick_at_lunar_date(0, 0, 10, true, 1)
	var leap_ten := calendar.date_from_sim_tick(leap_ten_tick)
	if leap_ten != null:
		_expect_equal(failures, leap_ten.is_leap_month, true, "1984甲子年应包含闰十月。")
		_expect_equal(failures, leap_ten.lunar_month, 10, "1984甲子年的闰月应为十月。")
		_expect_equal(failures, leap_ten.month_day_count, 29, "1984甲子年闰十月应为29天。")
	else:
		failures.append("应能定位1984甲子年闰十月。")
	_expect_equal(failures, calendar.get_current_month_start_tick(leap_ten_tick + 1234), leap_ten_tick, "闰月内任意时刻应返回闰月初一起点。")
	_expect_equal(failures, calendar.get_next_month_start_tick(leap_ten_tick), leap_ten_tick + 29 * 1440, "闰十月下一月界应精确跨越29天。")
	_expect_equal(failures, calendar.get_ticks_until_next_month(leap_ten_tick + 1440), 28 * 1440, "距离下一月界应扣除月内已过时间。")
	var leap_info := calendar.get_current_month_info(leap_ten_tick)
	_expect_equal(failures, leap_info.get("is_leap_month"), true, "月信息应标记闰月。")
	_expect_equal(failures, leap_info.get("day_count"), 29, "月信息应暴露大小月长度。")

	var leap_eleven_tick := calendar.sim_tick_at_lunar_date(0, 49, 11, true, 1)
	var leap_eleven := calendar.date_from_sim_tick(leap_eleven_tick)
	if leap_eleven != null:
		_expect_equal(failures, leap_eleven.ganzhi, "癸丑", "2033模板年应为癸丑年。")
		_expect_equal(failures, leap_eleven.is_leap_month, true, "2033癸丑年应包含闰十一月。")
	else:
		failures.append("应能定位2033癸丑年闰十一月。")

	var cycle_last := calendar.date_from_sim_tick(calendar.get_cycle_tick_count() - 1)
	var cycle_next := calendar.date_from_sim_tick(calendar.get_cycle_tick_count())
	if cycle_last != null:
		_expect_equal(failures, cycle_last.jiazi_cycle, 1, "边界前仍应位于第一甲子。")
		_expect_equal(failures, cycle_last.ganzhi, "癸亥", "第一甲子最后一年应为癸亥。")
		_expect_equal(failures, cycle_last.lunar_month, 12, "甲子边界前应为十二月。")
		_expect_equal(failures, cycle_last.lunar_day, 30, "选定癸亥年最后一日应为三十。")
	if cycle_next != null:
		_expect_equal(failures, cycle_next.jiazi_cycle, 2, "边界后应进入第二甲子。")
		_expect_equal(failures, cycle_next.ganzhi, "甲子", "边界后应回到甲子年。")
		_expect_equal(failures, cycle_next.lunar_month, 1, "边界后应回到正月。")
		_expect_equal(failures, cycle_next.lunar_day, 1, "边界后应回到初一。")
	var last_month_start := calendar.sim_tick_at_lunar_date(0, 59, 12, false, 1)
	_expect_equal(failures, calendar.get_next_month_start_tick(last_month_start), calendar.get_cycle_tick_count(), "癸亥年末下一月界应进入第二甲子。")

	_expect_equal(failures, calendar.sim_tick_at_lunar_date(0, 0, 2, false, 30), -1, "29天的二月不应接受三十。")
	_expect_equal(failures, calendar.sim_tick_at_lunar_date(0, 1, 10, true, 1), -1, "不存在的闰月应被拒绝。")

	var invalid_calendar := CalendarService.new()
	var invalid_errors := invalid_calendar.load_tables(
		"res://data/tables/calendar_years.csv",
		"res://tests/fixtures/calendar_months_invalid_day_count.csv"
	)
	if invalid_errors.is_empty():
		failures.append("包含28天月份的损坏历表必须被拒绝。")
	if invalid_calendar.is_loaded:
		failures.append("校验失败的历表不得标记为已加载。")
	return failures


func _expect_not_null(failures: Array[String], actual: Variant, message: String) -> void:
	if actual == null:
		failures.append(message)


func _expect_equal(failures: Array[String], actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		failures.append("%s 期望=%s 实际=%s" % [message, str(expected), str(actual)])
