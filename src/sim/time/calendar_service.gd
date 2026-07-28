class_name CalendarService
extends RefCounted

const MINUTES_PER_DAY: int = 1440
const EXPECTED_YEAR_COUNT: int = 60
const EXPECTED_MONTH_COUNT: int = 742
const EXPECTED_CYCLE_DAY_COUNT: int = 21912
const DEFAULT_YEARS_PATH: String = "res://data/tables/calendar_years.csv"
const DEFAULT_MONTHS_PATH: String = "res://data/tables/calendar_months.csv"
const YEAR_HEADER: Array[String] = [
	"year_index", "heavenly_stem", "earthly_branch", "ganzhi", "month_count",
]
const MONTH_HEADER: Array[String] = [
	"year_index", "month_sequence", "lunar_month", "is_leap", "day_count",
]
const HEAVENLY_STEMS: Array[String] = ["甲", "乙", "丙", "丁", "戊", "己", "庚", "辛", "壬", "癸"]
const EARTHLY_BRANCHES: Array[String] = ["子", "丑", "寅", "卯", "辰", "巳", "午", "未", "申", "酉", "戌", "亥"]
const SHICHEN_NAMES: Array[String] = ["子", "丑", "寅", "卯", "辰", "巳", "午", "未", "申", "酉", "戌", "亥"]

var _years: Array[CalendarYearDefinition] = []
var _cycle_day_count: int = 0
var _is_loaded: bool = false

var is_loaded: bool:
	get:
		return _is_loaded


func load_default_tables() -> Array[String]:
	return load_tables(DEFAULT_YEARS_PATH, DEFAULT_MONTHS_PATH)


func load_tables(years_path: String, months_path: String) -> Array[String]:
	_years.clear()
	_cycle_day_count = 0
	_is_loaded = false
	var errors: Array[String] = []
	_read_years(years_path, errors)
	if errors.is_empty():
		_read_months(months_path, errors)
	if errors.is_empty():
		_validate_loaded_calendar(errors)
	if errors.is_empty():
		_is_loaded = true
	else:
		_years.clear()
		_cycle_day_count = 0
	return errors


func get_year_count() -> int:
	return _years.size()


func get_month_count() -> int:
	var result: int = 0
	for year: CalendarYearDefinition in _years:
		result += year.months.size()
	return result


func get_month_count_before_year(year_index_exclusive: int) -> int:
	if not _is_loaded or year_index_exclusive < 0 or year_index_exclusive > _years.size():
		return -1
	var result: int = 0
	for year_index: int in range(year_index_exclusive):
		result += _years[year_index].months.size()
	return result


func get_cycle_day_count() -> int:
	return _cycle_day_count


func get_cycle_tick_count() -> int:
	return _cycle_day_count * MINUTES_PER_DAY


func get_current_month_start_tick(absolute_sim_tick: int) -> int:
	var date := date_from_sim_tick(absolute_sim_tick)
	if date == null:
		return -1
	return sim_tick_at_lunar_date(
		date.jiazi_cycle - 1,
		date.year_index,
		date.lunar_month,
		date.is_leap_month,
		1,
		0
	)


func get_next_month_start_tick(absolute_sim_tick: int) -> int:
	var date := date_from_sim_tick(absolute_sim_tick)
	var month_start := get_current_month_start_tick(absolute_sim_tick)
	if date == null or month_start < 0:
		return -1
	if month_start > 9223372036854775807 - date.month_day_count * MINUTES_PER_DAY:
		return -1
	return month_start + date.month_day_count * MINUTES_PER_DAY


func get_ticks_until_next_month(absolute_sim_tick: int) -> int:
	var next_month_start := get_next_month_start_tick(absolute_sim_tick)
	return -1 if next_month_start < 0 else next_month_start - absolute_sim_tick


func get_current_month_info(absolute_sim_tick: int) -> Dictionary:
	var date := date_from_sim_tick(absolute_sim_tick)
	if date == null:
		return {}
	return {
		"day_count": date.month_day_count,
		"is_leap_month": date.is_leap_month,
		"jiazi_cycle": date.jiazi_cycle,
		"lunar_month": date.lunar_month,
		"month_sequence": date.month_sequence,
		"start_sim_tick": get_current_month_start_tick(absolute_sim_tick),
		"year_index": date.year_index,
	}


func date_from_sim_tick(absolute_sim_tick: int) -> LunarDateSnapshot:
	if not _is_loaded or absolute_sim_tick < 0:
		return null

	var day_offset: int = absolute_sim_tick / MINUTES_PER_DAY
	var minute_of_day: int = absolute_sim_tick % MINUTES_PER_DAY
	var cycle_index: int = day_offset / _cycle_day_count
	var day_in_cycle: int = day_offset % _cycle_day_count
	var selected_year: CalendarYearDefinition = null
	for year: CalendarYearDefinition in _years:
		if day_in_cycle < year.start_day_in_cycle + year.total_day_count:
			selected_year = year
			break
	if selected_year == null:
		return null

	var day_in_year: int = day_in_cycle - selected_year.start_day_in_cycle
	var selected_month: CalendarMonthDefinition = null
	for month: CalendarMonthDefinition in selected_year.months:
		if day_in_year < month.start_day_in_year + month.day_count:
			selected_month = month
			break
	if selected_month == null:
		return null

	var hour: int = minute_of_day / 60
	var shichen_index: int = ((hour + 1) / 2) % SHICHEN_NAMES.size()
	var snapshot := LunarDateSnapshot.new()
	snapshot.absolute_sim_tick = absolute_sim_tick
	snapshot.jiazi_cycle = cycle_index + 1
	snapshot.year_index = selected_year.year_index
	snapshot.ganzhi = selected_year.ganzhi
	snapshot.month_sequence = selected_month.month_sequence
	snapshot.lunar_month = selected_month.lunar_month
	snapshot.is_leap_month = selected_month.is_leap
	snapshot.lunar_day = day_in_year - selected_month.start_day_in_year + 1
	snapshot.month_day_count = selected_month.day_count
	snapshot.hour = hour
	snapshot.minute = minute_of_day % 60
	snapshot.shichen = SHICHEN_NAMES[shichen_index]
	return snapshot


func sim_tick_at_lunar_date(
	cycle_index: int,
	year_index: int,
	lunar_month: int,
	is_leap_month: bool,
	lunar_day: int,
	minute_of_day: int = 0
) -> int:
	if not _is_loaded or cycle_index < 0:
		return -1
	if year_index < 0 or year_index >= _years.size():
		return -1
	if minute_of_day < 0 or minute_of_day >= MINUTES_PER_DAY:
		return -1

	var year: CalendarYearDefinition = _years[year_index]
	var selected_month: CalendarMonthDefinition = null
	for month: CalendarMonthDefinition in year.months:
		if month.lunar_month == lunar_month and month.is_leap == is_leap_month:
			selected_month = month
			break
	if selected_month == null or lunar_day < 1 or lunar_day > selected_month.day_count:
		return -1

	var absolute_day: int = (
		cycle_index * _cycle_day_count
		+ year.start_day_in_cycle
		+ selected_month.start_day_in_year
		+ lunar_day - 1
	)
	return absolute_day * MINUTES_PER_DAY + minute_of_day


func _read_years(path: String, errors: Array[String]) -> void:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		errors.append("无法打开历法年表：%s" % path)
		return
	var header := file.get_csv_line()
	if not _header_matches(header, YEAR_HEADER):
		errors.append("历法年表表头不匹配：%s" % path)
		return

	while not file.eof_reached():
		var row := file.get_csv_line()
		if row.size() == 1 and row[0].strip_edges().is_empty():
			continue
		if row.size() != YEAR_HEADER.size():
			errors.append("历法年表字段数错误：%s" % ",".join(row))
			continue
		if not row[0].is_valid_int() or not row[4].is_valid_int():
			errors.append("历法年表整数字段无效：%s" % ",".join(row))
			continue

		var year_index: int = row[0].to_int()
		if year_index != _years.size():
			errors.append("历法年序必须从0连续递增，实际为%d。" % year_index)
			continue
		var year := CalendarYearDefinition.new()
		year.year_index = year_index
		year.heavenly_stem = row[1]
		year.earthly_branch = row[2]
		year.ganzhi = row[3]
		year.declared_month_count = row[4].to_int()
		_years.append(year)


func _read_months(path: String, errors: Array[String]) -> void:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		errors.append("无法打开历法月表：%s" % path)
		return
	var header := file.get_csv_line()
	if not _header_matches(header, MONTH_HEADER):
		errors.append("历法月表表头不匹配：%s" % path)
		return

	while not file.eof_reached():
		var row := file.get_csv_line()
		if row.size() == 1 and row[0].strip_edges().is_empty():
			continue
		if row.size() != MONTH_HEADER.size():
			errors.append("历法月表字段数错误：%s" % ",".join(row))
			continue
		if not row[0].is_valid_int() or not row[1].is_valid_int() or not row[2].is_valid_int() or not row[4].is_valid_int():
			errors.append("历法月表整数字段无效：%s" % ",".join(row))
			continue
		if row[3] != "true" and row[3] != "false":
			errors.append("历法月表is_leap必须为true或false：%s" % ",".join(row))
			continue

		var year_index: int = row[0].to_int()
		if year_index < 0 or year_index >= _years.size():
			errors.append("历法月表year_index越界：%d" % year_index)
			continue
		var year: CalendarYearDefinition = _years[year_index]
		var month_sequence: int = row[1].to_int()
		if month_sequence != year.months.size() + 1:
			errors.append("year_index=%d的month_sequence必须连续，实际为%d。" % [year_index, month_sequence])
			continue

		var month := CalendarMonthDefinition.new()
		month.year_index = year_index
		month.month_sequence = month_sequence
		month.lunar_month = row[2].to_int()
		month.is_leap = row[3] == "true"
		month.day_count = row[4].to_int()
		year.months.append(month)


func _validate_loaded_calendar(errors: Array[String]) -> void:
	if _years.size() != EXPECTED_YEAR_COUNT:
		errors.append("历法年表必须恰好包含60年，实际为%d。" % _years.size())
		return

	var seen_ganzhi: Dictionary = {}
	var running_cycle_day: int = 0
	var total_month_count: int = 0
	for year: CalendarYearDefinition in _years:
		var expected_stem: String = HEAVENLY_STEMS[year.year_index % HEAVENLY_STEMS.size()]
		var expected_branch: String = EARTHLY_BRANCHES[year.year_index % EARTHLY_BRANCHES.size()]
		if year.heavenly_stem != expected_stem or year.earthly_branch != expected_branch or year.ganzhi != expected_stem + expected_branch:
			errors.append("year_index=%d的干支顺序错误。" % year.year_index)
		if seen_ganzhi.has(year.ganzhi):
			errors.append("干支重复：%s。" % year.ganzhi)
		seen_ganzhi[year.ganzhi] = true
		if year.declared_month_count != year.months.size():
			errors.append("year_index=%d声明月数与月表不符。" % year.year_index)
		if year.months.size() != 12 and year.months.size() != 13:
			errors.append("year_index=%d必须包含12或13个月。" % year.year_index)

		year.start_day_in_cycle = running_cycle_day
		var running_year_day: int = 0
		var expected_regular_month: int = 1
		var leap_count: int = 0
		for month_index: int in range(year.months.size()):
			var month: CalendarMonthDefinition = year.months[month_index]
			month.start_day_in_year = running_year_day
			if month.day_count != 29 and month.day_count != 30:
				errors.append("year_index=%d month_sequence=%d的月长必须为29或30。" % [year.year_index, month.month_sequence])
			if month.lunar_month < 1 or month.lunar_month > 12:
				errors.append("year_index=%d month_sequence=%d的月号越界。" % [year.year_index, month.month_sequence])
			if month.is_leap:
				leap_count += 1
				if month_index == 0:
					errors.append("year_index=%d的闰月不能为第一月。" % year.year_index)
				else:
					var previous: CalendarMonthDefinition = year.months[month_index - 1]
					if previous.is_leap or previous.lunar_month != month.lunar_month:
						errors.append("year_index=%d的闰月必须紧跟同名普通月。" % year.year_index)
			else:
				if month.lunar_month != expected_regular_month:
					errors.append("year_index=%d的普通月顺序错误，应为%d，实际为%d。" % [year.year_index, expected_regular_month, month.lunar_month])
				expected_regular_month += 1
			running_year_day += month.day_count
		if expected_regular_month != 13:
			errors.append("year_index=%d没有完整包含正月至十二月。" % year.year_index)
		if leap_count > 1:
			errors.append("year_index=%d包含多于一个闰月。" % year.year_index)
		year.total_day_count = running_year_day
		running_cycle_day += running_year_day
		total_month_count += year.months.size()

	_cycle_day_count = running_cycle_day
	if total_month_count != EXPECTED_MONTH_COUNT:
		errors.append("选定六十年表应包含%d个月，实际为%d。" % [EXPECTED_MONTH_COUNT, total_month_count])
	if _cycle_day_count != EXPECTED_CYCLE_DAY_COUNT:
		errors.append("选定六十年表应包含%d天，实际为%d。" % [EXPECTED_CYCLE_DAY_COUNT, _cycle_day_count])


func _header_matches(actual: PackedStringArray, expected: Array[String]) -> bool:
	if actual.size() != expected.size():
		return false
	for index: int in range(expected.size()):
		if actual[index] != expected[index]:
			return false
	return true
