param(
	[Parameter(Mandatory = $true)]
	[string]$SourceDirectory,

	[Parameter(Mandatory = $true)]
	[string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'

$startGregorianYear = 1984
$boundaryGregorianYear = 2044
$datePattern = '(?<date>\d{4}年\d{1,2}月\d{1,2}日)\s+(?<lunar>\S+)\s+星期[一二三四五六日]'
$culture = [Globalization.CultureInfo]::InvariantCulture
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Convert-LunarMonthNumber {
	param([string]$MonthName)

	$normalName = $MonthName.Replace('閏', '')
	switch ($normalName) {
		'正月' { return 1 }
		'二月' { return 2 }
		'三月' { return 3 }
		'四月' { return 4 }
		'五月' { return 5 }
		'六月' { return 6 }
		'七月' { return 7 }
		'八月' { return 8 }
		'九月' { return 9 }
		'十月' { return 10 }
		'十一月' { return 11 }
		'十二月' { return 12 }
		default { throw "无法识别农历月名：$MonthName" }
	}
}

if (-not (Test-Path -LiteralPath $SourceDirectory -PathType Container)) {
	throw "源目录不存在：$SourceDirectory"
}

$monthStarts = [System.Collections.Generic.List[object]]::new()

foreach ($gregorianYear in $startGregorianYear..$boundaryGregorianYear) {
	$sourcePath = Join-Path $SourceDirectory "T$($gregorianYear)c.txt"
	if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
		throw "缺少香港天文台年表：$sourcePath"
	}

	$content = Get-Content -LiteralPath $sourcePath -Raw -Encoding UTF8
	$matches = [regex]::Matches($content, $datePattern)
	$expectedDayCount = if ([datetime]::IsLeapYear($gregorianYear)) { 366 } else { 365 }
	if ($matches.Count -ne $expectedDayCount) {
		throw "$gregorianYear 年应有 $expectedDayCount 条日期，实际解析 $($matches.Count) 条。"
	}

	foreach ($match in $matches) {
		$lunarName = $match.Groups['lunar'].Value
		if ($lunarName -notmatch '月$') {
			continue
		}

		$monthStarts.Add([pscustomobject]@{
			Date = [datetime]::ParseExact($match.Groups['date'].Value, 'yyyy年M月d日', $culture)
			LunarName = $lunarName
			LunarMonth = Convert-LunarMonthNumber $lunarName
			IsLeap = $lunarName.StartsWith('閏')
		})
	}
}

$monthStarts = @($monthStarts | Sort-Object Date)
$cycleStart = $monthStarts | Where-Object { $_.Date.Year -eq 1984 -and $_.LunarName -eq '正月' } | Select-Object -First 1
$cycleBoundary = $monthStarts | Where-Object { $_.Date.Year -eq 2044 -and $_.LunarName -eq '正月' } | Select-Object -First 1

if ($null -eq $cycleStart -or $null -eq $cycleBoundary) {
	throw '无法定位 1984 甲子年或 2044 年边界的正月初一。'
}

$cycleMonthStarts = @($monthStarts | Where-Object {
	$_.Date -ge $cycleStart.Date -and $_.Date -le $cycleBoundary.Date
})
$newYearStarts = @($cycleMonthStarts | Where-Object { $_.LunarName -eq '正月' })

if ($newYearStarts.Count -ne 61) {
	throw "应定位 61 个农历新年边界，实际为 $($newYearStarts.Count)。"
}

$heavenlyStems = @('甲', '乙', '丙', '丁', '戊', '己', '庚', '辛', '壬', '癸')
$earthlyBranches = @('子', '丑', '寅', '卯', '辰', '巳', '午', '未', '申', '酉', '戌', '亥')
$yearRows = [System.Collections.Generic.List[string]]::new()
$monthRows = [System.Collections.Generic.List[string]]::new()
$yearRows.Add('year_index,heavenly_stem,earthly_branch,ganzhi,month_count')
$monthRows.Add('year_index,month_sequence,lunar_month,is_leap,day_count')

for ($yearIndex = 0; $yearIndex -lt 60; $yearIndex++) {
	$yearStart = $newYearStarts[$yearIndex].Date
	$nextYearStart = $newYearStarts[$yearIndex + 1].Date
	$yearMonths = @($cycleMonthStarts | Where-Object {
		$_.Date -ge $yearStart -and $_.Date -lt $nextYearStart
	})

	if ($yearMonths.Count -ne 12 -and $yearMonths.Count -ne 13) {
		throw "year_index=$yearIndex 应有 12 或 13 个月，实际为 $($yearMonths.Count)。"
	}

	$stem = $heavenlyStems[$yearIndex % $heavenlyStems.Count]
	$branch = $earthlyBranches[$yearIndex % $earthlyBranches.Count]
	$yearRows.Add("$yearIndex,$stem,$branch,$stem$branch,$($yearMonths.Count)")

	for ($monthIndex = 0; $monthIndex -lt $yearMonths.Count; $monthIndex++) {
		$current = $yearMonths[$monthIndex]
		$next = $cycleMonthStarts | Where-Object { $_.Date -gt $current.Date } | Select-Object -First 1
		if ($null -eq $next) {
			throw "无法计算 year_index=$yearIndex 最后一月的日数。"
		}

		$dayCount = ($next.Date - $current.Date).Days
		if ($dayCount -ne 29 -and $dayCount -ne 30) {
			throw "year_index=$yearIndex month_sequence=$($monthIndex + 1) 的日数为 $dayCount。"
		}

		$isLeapValue = if ($current.IsLeap) { 'true' } else { 'false' }
		$monthRows.Add("$yearIndex,$($monthIndex + 1),$($current.LunarMonth),$isLeapValue,$dayCount")
	}
}

if (-not (Test-Path -LiteralPath $OutputDirectory -PathType Container)) {
	New-Item -ItemType Directory -Path $OutputDirectory | Out-Null
}

$yearsPath = Join-Path $OutputDirectory 'calendar_years.csv'
$monthsPath = Join-Path $OutputDirectory 'calendar_months.csv'
# Static data hashes are part of the runtime contract. Always emit UTF-8 without
# BOM and LF line endings so generation is byte-identical on every platform.
[IO.File]::WriteAllText($yearsPath, ([string]::Join("`n", $yearRows) + "`n"), $utf8NoBom)
[IO.File]::WriteAllText($monthsPath, ([string]::Join("`n", $monthRows) + "`n"), $utf8NoBom)

$cycleDays = ($cycleBoundary.Date - $cycleStart.Date).Days
Write-Output "YEARS=60"
Write-Output "MONTHS=$($monthRows.Count - 1)"
Write-Output "CYCLE_DAYS=$cycleDays"
Write-Output "START=$($cycleStart.Date.ToString('yyyy-MM-dd'))"
Write-Output "BOUNDARY=$($cycleBoundary.Date.ToString('yyyy-MM-dd'))"
Write-Output "YEARS_CSV=$yearsPath"
Write-Output "MONTHS_CSV=$monthsPath"
