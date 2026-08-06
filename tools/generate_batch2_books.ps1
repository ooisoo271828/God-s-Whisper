[CmdletBinding()]
param(
	[string]$BookDesignPath,
	[string]$StagePoolPath,
	[string]$PathsPath,
	[string]$RealmsPath,
	[string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $scriptRoot

if ([string]::IsNullOrWhiteSpace($BookDesignPath)) {
	$BookDesignPath = Join-Path $repoRoot 'data/design/technique_books_design.csv'
}
if ([string]::IsNullOrWhiteSpace($StagePoolPath)) {
	$StagePoolPath = Join-Path $repoRoot 'data/design/stage_book_pools.csv'
}
if ([string]::IsNullOrWhiteSpace($PathsPath)) {
	$PathsPath = Join-Path $repoRoot 'data/tables/paths.csv'
}
if ([string]::IsNullOrWhiteSpace($RealmsPath)) {
	$RealmsPath = Join-Path $repoRoot 'data/tables/realms.csv'
}
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
	$OutputDirectory = Join-Path $repoRoot 'data/generated/batch2'
}

function Get-FullPath {
	param([string]$Path)

	if ([IO.Path]::IsPathRooted($Path)) {
		return [IO.Path]::GetFullPath($Path)
	}

	return [IO.Path]::GetFullPath((Join-Path (Get-Location).Path $Path))
}

$BookDesignPath = Get-FullPath $BookDesignPath
$StagePoolPath = Get-FullPath $StagePoolPath
$PathsPath = Get-FullPath $PathsPath
$RealmsPath = Get-FullPath $RealmsPath
$OutputDirectory = Get-FullPath $OutputDirectory

function Read-ValidatedCsv {
	param(
		[string]$Path,
		[string]$Label,
		[string[]]$RequiredColumns
	)

	if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
		throw "$Label 不存在：$Path"
	}

	try {
		$rows = @(Import-Csv -LiteralPath $Path -Encoding UTF8)
	} catch {
		throw "$Label 不是有效 CSV：$($_.Exception.Message)"
	}

	if ($rows.Count -eq 0) {
		throw "$Label 为空：$Path"
	}

	$actualColumns = @($rows[0].PSObject.Properties | ForEach-Object { $_.Name })
	if ($actualColumns.Count -ne $RequiredColumns.Count) {
		throw "$Label 列不匹配。"
	}

	for ($columnIndex = 0; $columnIndex -lt $RequiredColumns.Count; $columnIndex++) {
		if ($actualColumns[$columnIndex] -cne $RequiredColumns[$columnIndex]) {
			throw "$Label 列不匹配：需要 '$($RequiredColumns[$columnIndex])'，实际为 '$($actualColumns[$columnIndex])'。"
		}
	}

	$rowNumber = 1
	foreach ($row in $rows) {
		foreach ($column in $RequiredColumns) {
			$value = $row.$column
			if ($null -eq $value -or [string]::IsNullOrWhiteSpace([string]$value)) {
				throw "$Label 第 $rowNumber 行的 '$column' 为空。"
			}
		}
		$rowNumber++
	}

	return $rows
}

function Convert-ToInteger {
	param(
		[string]$Value,
		[string]$Label
	)

	$number = 0
	if (-not [int]::TryParse(
			$Value,
			[Globalization.NumberStyles]::Integer,
			[Globalization.CultureInfo]::InvariantCulture,
			[ref]$number)) {
		throw "$Label 不是有效整数：$Value"
	}

	return $number
}

function Assert-DefinitionId {
	param(
		[string]$Id,
		[string]$Label
	)

	if ($Id.Length -gt 96 -or $Id -notmatch '^[a-z][a-z0-9_]*$' -or
		$Id.StartsWith('_') -or $Id.EndsWith('_') -or $Id.Contains('__')) {
		throw "$Label 不是合法定义 ID：$Id"
	}
}

function Add-GeneratedId {
	param(
		[string]$Id,
		[string]$Label,
		[hashtable]$Seen
	)

	Assert-DefinitionId $Id $Label
	if ($Seen.ContainsKey($Id)) {
		throw "生成 ID 重复：$Id"
	}
	$Seen.Add($Id, $Label)
}

function Get-BookToken {
	param([string]$SourceBookId)

	$utf8 = New-Object System.Text.UTF8Encoding($false)
	$sha256 = [Security.Cryptography.SHA256]::Create()
	try {
		$hash = $sha256.ComputeHash($utf8.GetBytes($SourceBookId))
	} finally {
		$sha256.Dispose()
	}

	return ([BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant().Substring(0, 16))
}

function Convert-ToCsvField {
	param([object]$Value)

	$text = if ($null -eq $Value) { '' } else { [string]$Value }
	if ($text.IndexOf(',') -ge 0 -or $text.IndexOf('"') -ge 0 -or
		$text.IndexOf("`r") -ge 0 -or $text.IndexOf("`n") -ge 0) {
		return '"' + $text.Replace('"', '""') + '"'
	}

	return $text
}

function Convert-ToRfc4180Csv {
	param(
		[string[]]$Headers,
		[object[]]$Rows
	)

	$lines = New-Object 'System.Collections.Generic.List[string]'
	$headerFields = New-Object 'System.Collections.Generic.List[string]'
	foreach ($header in $Headers) {
		[void]$headerFields.Add((Convert-ToCsvField $header))
	}
	[void]$lines.Add([string]::Join(',', $headerFields.ToArray()))

	foreach ($row in $Rows) {
		$fields = New-Object 'System.Collections.Generic.List[string]'
		foreach ($header in $Headers) {
			[void]$fields.Add((Convert-ToCsvField $row.$header))
		}
		[void]$lines.Add([string]::Join(',', $fields.ToArray()))
	}

	return ([string]::Join("`n", $lines.ToArray()) + "`n")
}

$pathRows = @(Read-ValidatedCsv $PathsPath 'paths.csv' @(
	'path_id', 'display_name', 'max_realm_id', 'sort_order'
))
$realmRows = @(Read-ValidatedCsv $RealmsPath 'realms.csv' @(
	'realm_id', 'display_name', 'rank', 'sort_order'
))
$designRows = @(Read-ValidatedCsv $BookDesignPath 'technique_books_design.csv' @(
	'path_id', 'path_name', 'book_id', 'book_name', 'realm_rank', 'realm_display', 'origin'
))
$stageRows = @(Read-ValidatedCsv $StagePoolPath 'stage_book_pools.csv' @(
	'path_id', 'path_name', 'target_realm_rank', 'stage_name', 'pool_index', 'book_name'
))

$realmById = @{}
$realmByRank = @{}
foreach ($row in $realmRows) {
	$rank = Convert-ToInteger $row.rank 'realm.rank'
	if ($realmById.ContainsKey($row.realm_id) -or $realmByRank.ContainsKey($rank)) {
		throw 'realms.csv 包含重复 realm_id 或 rank。'
	}

	$realm = [pscustomobject]@{
		RealmId = [string]$row.realm_id
		DisplayName = [string]$row.display_name
		Rank = $rank
	}
	$realmById.Add($realm.RealmId, $realm)
	$realmByRank.Add($realm.Rank, $realm)
}

if ($pathRows.Count -ne 6) {
	throw "paths.csv 必须包含恰好 6 个路径，实际为 $($pathRows.Count)。"
}

$pathById = @{}
$pathOrder = New-Object 'System.Collections.Generic.List[string]'
foreach ($row in $pathRows) {
	if ($pathById.ContainsKey($row.path_id)) {
		throw "paths.csv 包含重复 path_id：$($row.path_id)"
	}
	if (-not $realmById.ContainsKey($row.max_realm_id)) {
		throw "路径 $($row.path_id) 引用了不存在的 max_realm_id：$($row.max_realm_id)"
	}

	$path = [pscustomobject]@{
		PathId = [string]$row.path_id
		DisplayName = [string]$row.display_name
		MaxRealmRank = $realmById[$row.max_realm_id].Rank
	}
	$pathById.Add($path.PathId, $path)
	[void]$pathOrder.Add($path.PathId)
}

if ($designRows.Count -ne 124) {
	throw "设计表必须包含恰好 124 行，实际为 $($designRows.Count)。"
}

$bookById = @{}
$bookByName = @{}
$books = New-Object 'System.Collections.Generic.List[object]'
$allGeneratedIds = @{}
$bookIndex = 0

foreach ($row in $designRows) {
	$realmRank = Convert-ToInteger $row.realm_rank 'technique_books_design.realm_rank'
	if (-not $realmByRank.ContainsKey($realmRank)) {
		throw "设计书籍 $($row.book_id) 引用了不存在的 realm rank：$realmRank"
	}
	if ($bookById.ContainsKey($row.book_id)) {
		throw "设计表包含重复 book_id：$($row.book_id)"
	}
	if ($bookByName.ContainsKey($row.book_name)) {
		throw "设计表包含重复 book_name：$($row.book_name)"
	}

	if ($row.origin -cne 'shared' -and $row.origin -cne 'path') {
		throw "设计书籍 $($row.book_id) 的 origin 无效：$($row.origin)"
	}
	if ($row.origin -ceq 'shared') {
		if ($row.path_id -cne 'shared') {
			throw "共享书籍 $($row.book_id) 必须使用 path_id=shared。"
		}
	} else {
		if (-not $pathById.ContainsKey($row.path_id)) {
			throw "设计书籍 $($row.book_id) 引用了不存在的 path_id：$($row.path_id)"
		}
		if ($row.path_name -cne $pathById[$row.path_id].DisplayName) {
			throw "设计书籍 $($row.book_id) 的 path_name 与路径表不匹配。"
		}
		if ($realmRank -gt $pathById[$row.path_id].MaxRealmRank) {
			throw "设计书籍 $($row.book_id) 超出路径的最大境界。"
		}
	}
	if ($row.realm_display -cne $realmByRank[$realmRank].DisplayName) {
		throw "设计书籍 $($row.book_id) 的 realm_display 与 realm rank 不匹配。"
	}

	$token = Get-BookToken $row.book_id
	$techniqueId = "technique_b2_$token"
	$chapterId = "chapter_b2_${token}_1"
	$itemId = "item_book_b2_$token"
	Add-GeneratedId $techniqueId 'technique_id' $allGeneratedIds
	Add-GeneratedId $chapterId 'chapter_id' $allGeneratedIds
	Add-GeneratedId $itemId 'item_id' $allGeneratedIds

	$book = [pscustomobject]@{
		SourceBookId = [string]$row.book_id
		SourceBookName = [string]$row.book_name
		PathId = [string]$row.path_id
		RealmId = [string]$realmByRank[$realmRank].RealmId
		RealmRank = $realmRank
		Origin = [string]$row.origin
		TechniqueId = $techniqueId
		ChapterId = $chapterId
		ItemId = $itemId
		SourceIndex = $bookIndex
	}
	$bookById.Add($book.SourceBookId, $book)
	$bookByName.Add($book.SourceBookName, $book)
	[void]$books.Add($book)
	$bookIndex++
}

$techniqueRows = New-Object 'System.Collections.Generic.List[object]'
$chapterRows = New-Object 'System.Collections.Generic.List[object]'
$itemRows = New-Object 'System.Collections.Generic.List[object]'
$mapRows = New-Object 'System.Collections.Generic.List[object]'

foreach ($book in $books) {
	$sortOrder = 1000 + ($book.SourceIndex * 10)
	$compatiblePaths = if ($book.Origin -ceq 'shared') {
		$pathOrder -join '|'
	} else {
		$book.PathId
	}

	[void]$techniqueRows.Add([pscustomobject]@{
		technique_id = $book.TechniqueId
		display_name = $book.SourceBookName
		realm_id = $book.RealmId
		compatible_path_ids = $compatiblePaths
		chapter_count = 1
		sort_order = $sortOrder
	})
	[void]$chapterRows.Add([pscustomobject]@{
		chapter_id = $book.ChapterId
		technique_id = $book.TechniqueId
		volume_index = 1
		chapter_index = 1
		display_name = $book.SourceBookName
		sort_order = $sortOrder
	})
	[void]$itemRows.Add([pscustomobject]@{
		item_id = $book.ItemId
		display_name = $book.SourceBookName
		item_category = 'technique_manual'
		is_stackable = 'false'
		max_stack = 1
		container_capacity = 0
		content_chapter_ids = $book.ChapterId
		description = $book.SourceBookName
	})
	[void]$mapRows.Add([pscustomobject]@{
		source_book_id = $book.SourceBookId
		source_book_name = $book.SourceBookName
		path_id = $book.PathId
		realm_id = $book.RealmId
		origin = $book.Origin
		technique_id = $book.TechniqueId
		chapter_id = $book.ChapterId
		book_item_id = $book.ItemId
		sort_order = $sortOrder
	})
}

if ($stageRows.Count -ne 120) {
	throw "stage_book_pools.csv 必须包含恰好 120 行，实际为 $($stageRows.Count)。"
}

$poolGroups = @{}
$stageRecords = New-Object 'System.Collections.Generic.List[object]'
foreach ($row in $stageRows) {
	if (-not $pathById.ContainsKey($row.path_id)) {
		throw "阶段池引用了不存在的 path_id：$($row.path_id)"
	}
	if ($row.path_name -cne $pathById[$row.path_id].DisplayName) {
		throw "阶段池 $($row.path_id) 的 path_name 与路径表不匹配。"
	}

	$targetRank = Convert-ToInteger $row.target_realm_rank 'stage_book_pools.target_realm_rank'
	if (-not $realmByRank.ContainsKey($targetRank)) {
		throw "阶段池引用了不存在的 target_realm_rank：$targetRank"
	}
	if ($targetRank -gt $pathById[$row.path_id].MaxRealmRank) {
		throw "阶段池 $($row.path_id) 超出路径的最大境界。"
	}
	$previousRank = $targetRank - 1
	if (-not $realmByRank.ContainsKey($previousRank)) {
		throw "阶段池 $($row.path_id) 的目标境界 rank=$targetRank 不存在前置境界 rank=$previousRank。"
	}

	$poolIndex = Convert-ToInteger $row.pool_index 'stage_book_pools.pool_index'
	if (-not $bookByName.ContainsKey($row.book_name)) {
		throw "阶段池书名未解析到设计行：$($row.book_name)"
	}
	$book = $bookByName[$row.book_name]
	if ($book.RealmRank -ne $previousRank) {
		throw "阶段池书籍 $($row.book_name) 必须来自目标境界的前置境界 rank=$previousRank。"
	}
	if ($book.Origin -ceq 'shared') {
		if ($book.PathId -cne 'shared') {
			throw "共享书籍 $($row.book_name) 的 path_id 无效。"
		}
	} elseif ($book.PathId -cne $row.path_id) {
		throw "路径书籍 $($row.book_name) 不属于阶段池路径 $($row.path_id)。"
	}

	$key = "$($row.path_id)|$targetRank"
	if (-not $poolGroups.ContainsKey($key)) {
		$poolGroups.Add($key, (New-Object 'System.Collections.Generic.List[object]'))
	}
	$record = [pscustomobject]@{
		PoolKey = $key
		PathId = [string]$row.path_id
		TargetRank = $targetRank
		PoolIndex = $poolIndex
		Book = $book
	}
	[void]$poolGroups[$key].Add($record)
	[void]$stageRecords.Add($record)
}

if ($poolGroups.Count -ne 12) {
	throw "阶段池必须包含恰好 12 个唯一池，实际为 $($poolGroups.Count)。"
}

$poolIdByKey = @{}
foreach ($key in $poolGroups.Keys) {
	$entries = @($poolGroups[$key])
	if ($entries.Count -ne 10) {
		throw "阶段池 $key 必须包含 10 本书，实际为 $($entries.Count)。"
	}

	$seenIndexes = @{}
	$seenBooks = @{}
	$ownCount = 0
	$sharedCount = 0
	foreach ($entry in $entries) {
		if ($entry.PoolIndex -lt 1 -or $entry.PoolIndex -gt 10 -or
			$seenIndexes.ContainsKey($entry.PoolIndex)) {
			throw "阶段池 $key 的 pool_index 必须唯一且为 1..10。"
		}
		$seenIndexes.Add($entry.PoolIndex, $true)
		if ($seenBooks.ContainsKey($entry.Book.SourceBookId)) {
			throw "阶段池 $key 包含重复书籍。"
		}
		$seenBooks.Add($entry.Book.SourceBookId, $true)

		if ($entry.Book.Origin -ceq 'shared') {
			$sharedCount++
		} else {
			$ownCount++
		}
	}
	for ($expectedIndex = 1; $expectedIndex -le 10; $expectedIndex++) {
		if (-not $seenIndexes.ContainsKey($expectedIndex)) {
			throw "阶段池 $key 缺少 pool_index=$expectedIndex。"
		}
	}
	if ($ownCount -ne 6 -or $sharedCount -ne 4) {
		throw "阶段池 $key 必须包含 6 本路径书和 4 本共享书。"
	}

	$parts = $key.Split('|')
	$poolId = "pool_b2_$($parts[0].Substring(5))_r$($parts[1])"
	Add-GeneratedId $poolId 'pool_id' $allGeneratedIds
	$poolIdByKey.Add($key, $poolId)
}

$poolRows = New-Object 'System.Collections.Generic.List[object]'
foreach ($entry in $stageRecords) {
	[void]$poolRows.Add([pscustomobject]@{
		pool_id = $poolIdByKey[$entry.PoolKey]
		path_id = $entry.PathId
		target_realm_id = $realmByRank[$entry.TargetRank].RealmId
		pool_index = $entry.PoolIndex
		book_item_id = $entry.Book.ItemId
		technique_id = $entry.Book.TechniqueId
		origin = $entry.Book.Origin
		sort_order = $entry.PoolIndex * 10
	})
}

if (-not (Test-Path -LiteralPath $OutputDirectory -PathType Container)) {
	New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$outputNames = @(
	'technique_definitions.csv',
	'technique_chapters.csv',
	'item_definitions.csv',
	'stage_book_pool_entries.csv',
	'book_id_map.csv'
)
$outputTexts = @{
	'technique_definitions.csv' = Convert-ToRfc4180Csv @(
		'technique_id', 'display_name', 'realm_id', 'compatible_path_ids', 'chapter_count', 'sort_order'
	) $techniqueRows.ToArray()
	'technique_chapters.csv' = Convert-ToRfc4180Csv @(
		'chapter_id', 'technique_id', 'volume_index', 'chapter_index', 'display_name', 'sort_order'
	) $chapterRows.ToArray()
	'item_definitions.csv' = Convert-ToRfc4180Csv @(
		'item_id', 'display_name', 'item_category', 'is_stackable', 'max_stack',
		'container_capacity', 'content_chapter_ids', 'description'
	) $itemRows.ToArray()
	'stage_book_pool_entries.csv' = Convert-ToRfc4180Csv @(
		'pool_id', 'path_id', 'target_realm_id', 'pool_index', 'book_item_id',
		'technique_id', 'origin', 'sort_order'
	) $poolRows.ToArray()
	'book_id_map.csv' = Convert-ToRfc4180Csv @(
		'source_book_id', 'source_book_name', 'path_id', 'realm_id', 'origin',
		'technique_id', 'chapter_id', 'book_item_id', 'sort_order'
	) $mapRows.ToArray()
}

$stageDirectory = Join-Path $OutputDirectory ('.batch2_stage_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stageDirectory -Force | Out-Null
try {
	$stagedPaths = @{}
	foreach ($name in $outputNames) {
		$stagedPath = Join-Path $stageDirectory $name
		[IO.File]::WriteAllText($stagedPath, $outputTexts[$name], $utf8NoBom)
		if (-not (Test-Path -LiteralPath $stagedPath -PathType Leaf)) {
			throw "临时输出未生成：$stagedPath"
		}
		$stagedPaths.Add($name, $stagedPath)
	}

	foreach ($name in $outputNames) {
		Move-Item -LiteralPath $stagedPaths[$name] -Destination (Join-Path $OutputDirectory $name) -Force
	}
} finally {
	if (Test-Path -LiteralPath $stageDirectory -PathType Container) {
		Remove-Item -LiteralPath $stageDirectory -Recurse -Force
	}
}

Write-Output "Generated batch 2A candidates: $OutputDirectory"
