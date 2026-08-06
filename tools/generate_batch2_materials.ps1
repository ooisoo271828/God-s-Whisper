[CmdletBinding()]
param(
	[string]$MinorMaterialsPath,
	[string]$MajorMaterialsPath,
	[string]$MajorRecipesPath,
	[string]$PathsPath,
	[string]$RealmsPath,
	[string]$OutputDir
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $scriptRoot

function Get-FullPath {
	param([string]$Path)
	if ([string]::IsNullOrWhiteSpace($Path)) {
		return ''
	}
	if ([IO.Path]::IsPathRooted($Path)) {
		return [IO.Path]::GetFullPath($Path)
	}
	return [IO.Path]::GetFullPath((Join-Path (Get-Location).Path $Path))
}

if ([string]::IsNullOrWhiteSpace($MinorMaterialsPath)) {
	$MinorMaterialsPath = Join-Path $repoRoot 'data/design/minor_breakthrough_materials.csv'
}
if ([string]::IsNullOrWhiteSpace($MajorMaterialsPath)) {
	$MajorMaterialsPath = Join-Path $repoRoot 'data/design/major_breakthrough_materials.csv'
}
if ([string]::IsNullOrWhiteSpace($MajorRecipesPath)) {
	$MajorRecipesPath = Join-Path $repoRoot 'data/design/major_breakthrough_recipes.csv'
}
if ([string]::IsNullOrWhiteSpace($PathsPath)) {
	$PathsPath = Join-Path $repoRoot 'data/tables/paths.csv'
}
if ([string]::IsNullOrWhiteSpace($RealmsPath)) {
	$RealmsPath = Join-Path $repoRoot 'data/tables/realms.csv'
}
if ([string]::IsNullOrWhiteSpace($OutputDir)) {
	$OutputDir = Join-Path $repoRoot 'data/generated/batch2'
}

$MinorMaterialsPath = Get-FullPath $MinorMaterialsPath
$MajorMaterialsPath = Get-FullPath $MajorMaterialsPath
$MajorRecipesPath = Get-FullPath $MajorRecipesPath
$PathsPath = Get-FullPath $PathsPath
$RealmsPath = Get-FullPath $RealmsPath
$OutputDir = Get-FullPath $OutputDir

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
	for ($i = 0; $i -lt $RequiredColumns.Count; $i++) {
		if ($actualColumns[$i] -cne $RequiredColumns[$i]) {
			throw "$Label 列不匹配：需要 '$($RequiredColumns[$i])'，实际为 '$($actualColumns[$i])'。"
		}
	}

	$rowNumber = 1
	foreach ($row in $rows) {
		foreach ($column in $RequiredColumns) {
			if ($null -eq $row.$column -or [string]::IsNullOrWhiteSpace([string]$row.$column)) {
				throw "$Label 第 $rowNumber 行的 '$column' 为空。"
			}
		}
		$rowNumber++
	}
	return $rows
}

function Convert-ToInteger {
	param([string]$Value, [string]$Label)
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

function Assert-Identifier {
	param([string]$Value, [string]$Label)
	if ($Value.Length -gt 96 -or
		$Value -notmatch '^[a-z][a-z0-9_]*$' -or
		$Value.StartsWith('_') -or
		$Value.EndsWith('_') -or
		$Value.Contains('__')) {
		throw "$Label 不是合法标识符：$Value"
	}
}

function Add-Unique {
	param(
		[string]$Value,
		[string]$Label,
		[hashtable]$Seen
	)
	Assert-Identifier $Value $Label
	if ($Seen.ContainsKey($Value)) {
		throw "$Label 重复：$Value"
	}
	$Seen.Add($Value, $true)
}

function Convert-ToCsvField {
	param([object]$Value)
	$text = if ($null -eq $Value) { '' } else { [string]$Value }
	if ($text.IndexOf(',') -ge 0 -or
		$text.IndexOf('"') -ge 0 -or
		$text.IndexOf("`r") -ge 0 -or
		$text.IndexOf("`n") -ge 0) {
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
$minorRows = @(Read-ValidatedCsv $MinorMaterialsPath 'minor_breakthrough_materials.csv' @(
	'path_id', 'path_name', 'realm_rank', 'realm_id', 'realm_display',
	'material_key', 'material_name'
))
$majorRows = @(Read-ValidatedCsv $MajorMaterialsPath 'major_breakthrough_materials.csv' @(
	'material_code', 'material_name', 'property'
))
$recipeRows = @(Read-ValidatedCsv $MajorRecipesPath 'major_breakthrough_recipes.csv' @(
	'path_id', 'path_name', 'target_realm_rank', 'target_realm_id',
	'stage_name', 'recipe_index', 'material_code'
))

if ($realmRows.Count -ne 4) {
	throw "realms.csv 必须包含恰好 4 行，实际为 $($realmRows.Count)。"
}
if ($pathRows.Count -ne 6) {
	throw "paths.csv 必须包含恰好 6 行，实际为 $($pathRows.Count)。"
}
if ($minorRows.Count -ne 12) {
	throw "minor_breakthrough_materials.csv 必须包含恰好 12 行，实际为 $($minorRows.Count)。"
}
if ($majorRows.Count -ne 32) {
	throw "major_breakthrough_materials.csv 必须包含恰好 32 行，实际为 $($majorRows.Count)。"
}
if ($recipeRows.Count -ne 42) {
	throw "major_breakthrough_recipes.csv 必须包含恰好 42 行，实际为 $($recipeRows.Count)。"
}

$realmById = @{}
$realmByRank = @{}
$realmNames = @{}
foreach ($row in $realmRows) {
	$realmId = [string]$row.realm_id
	$displayName = [string]$row.display_name
	$rank = Convert-ToInteger $row.rank 'realms.rank'
	$sortOrder = Convert-ToInteger $row.sort_order 'realms.sort_order'
	Assert-Identifier $realmId 'realm_id'
	if ($rank -lt 1) {
		throw "realm.rank 必须为正数：$rank"
	}
	if ($realmById.ContainsKey($realmId) -or $realmByRank.ContainsKey($rank)) {
		throw 'realms.csv 包含重复 realm_id 或 rank。'
	}
	if ($realmNames.ContainsKey($displayName)) {
		throw "realms.csv 包含重复 display_name：$displayName"
	}
	$realm = [pscustomobject]@{
		RealmId = $realmId
		DisplayName = $displayName
		Rank = $rank
		SortOrder = $sortOrder
	}
	$realmById.Add($realmId, $realm)
	$realmByRank.Add($rank, $realm)
	$realmNames.Add($displayName, $true)
}

$pathById = @{}
$pathNames = @{}
$pathRecords = New-Object 'System.Collections.Generic.List[object]'
foreach ($row in $pathRows) {
	$pathId = [string]$row.path_id
	$displayName = [string]$row.display_name
	$maxRealmId = [string]$row.max_realm_id
	$sortOrder = Convert-ToInteger $row.sort_order 'paths.sort_order'
	Assert-Identifier $pathId 'path_id'
	if ($pathId -notmatch '^path_[a-z][a-z0-9_]*$') {
		throw "path_id 格式无效：$pathId"
	}
	if ($pathById.ContainsKey($pathId)) {
		throw "paths.csv 包含重复 path_id：$pathId"
	}
	if ($pathNames.ContainsKey($displayName)) {
		throw "paths.csv 包含重复 display_name：$displayName"
	}
	if (-not $realmById.ContainsKey($maxRealmId)) {
		throw "路径 $pathId 引用了不存在的 max_realm_id：$maxRealmId"
	}
	$path = [pscustomobject]@{
		PathId = $pathId
		DisplayName = $displayName
		MaxRealmId = $maxRealmId
		MaxRealmRank = $realmById[$maxRealmId].Rank
		SortOrder = $sortOrder
	}
	$pathById.Add($pathId, $path)
	$pathNames.Add($displayName, $true)
	[void]$pathRecords.Add($path)
}

$orderedPaths = @($pathRecords.ToArray() | Sort-Object SortOrder, PathId)
$allItemIds = @{}
$sourceNames = @{}
$minorByKey = @{}
$minorRecords = New-Object 'System.Collections.Generic.List[object]'

foreach ($row in $minorRows) {
	$pathId = [string]$row.path_id
	$pathName = [string]$row.path_name
	$realmRank = Convert-ToInteger $row.realm_rank 'minor.realm_rank'
	$realmId = [string]$row.realm_id
	$realmDisplay = [string]$row.realm_display
	$materialKey = [string]$row.material_key
	$materialName = [string]$row.material_name

	if (-not $pathById.ContainsKey($pathId)) {
		throw "小突破材料引用了不存在的 path_id：$pathId"
	}
	$path = $pathById[$pathId]
	if ($pathName -cne $path.DisplayName) {
		throw "小突破材料 $materialKey 的 path_name 与路径表不匹配。"
	}
	if (-not $realmByRank.ContainsKey($realmRank)) {
		throw "小突破材料 $materialKey 引用了不存在的 realm rank：$realmRank"
	}
	$realm = $realmByRank[$realmRank]
	if ($realmId -cne $realm.RealmId -or $realmDisplay -cne $realm.DisplayName) {
		throw "小突破材料 $materialKey 的 realm 字段与权威表不匹配。"
	}
	if ($realmRank -lt 1 -or $realmRank -ge $path.MaxRealmRank) {
		throw "小突破材料 $materialKey 不在路径的小突破覆盖范围内。"
	}
	if ($materialKey -notmatch '^minor_[a-z][a-z0-9_]*_r([1-9][0-9]*)$') {
		throw "material_key 格式无效：$materialKey"
	}
	$keyRank = Convert-ToInteger $Matches[1] 'minor.material_key rank'
	$expectedKey = "minor_$($pathId.Substring(5))_r$realmRank"
	if ($materialKey -cne $expectedKey -or $keyRank -ne $realmRank) {
		throw "小突破材料 $materialKey 与 path/rank 不一致。"
	}
	if ($minorByKey.ContainsKey($materialKey)) {
		throw "小突破材料包含重复 material_key：$materialKey"
	}
	if ($sourceNames.ContainsKey($materialName)) {
		throw "材料名称重复：$materialName"
	}

	$itemId = "item_breakthrough_b2_$($materialKey.Substring(6))"
	Add-Unique $itemId 'item_id' $allItemIds
	$record = [pscustomobject]@{
		PathId = $pathId
		PathName = $pathName
		PathSort = $path.SortOrder
		RealmId = $realm.RealmId
		RealmRank = $realmRank
		MaterialKey = $materialKey
		MaterialName = $materialName
		ItemId = $itemId
	}
	$minorByKey.Add($materialKey, $record)
	$sourceNames.Add($materialName, $true)
	[void]$minorRecords.Add($record)
}

foreach ($path in $orderedPaths) {
	for ($rank = 1; $rank -lt $path.MaxRealmRank; $rank++) {
		$key = "minor_$($path.PathId.Substring(5))_r$rank"
		if (-not $minorByKey.ContainsKey($key)) {
			throw "小突破材料缺少覆盖：$($path.PathId) r$rank"
		}
	}
}

$majorByCode = @{}
$majorRecords = New-Object 'System.Collections.Generic.List[object]'
foreach ($row in $majorRows) {
	$code = [string]$row.material_code
	$materialName = [string]$row.material_name
	$codeNumber = Convert-ToInteger $code 'major.material_code'
	if ($codeNumber -lt 1 -or $codeNumber -gt 32 -or
		$code -cne $codeNumber.ToString('000')) {
		throw "高阶材料 code 必须为 001..032：$code"
	}
	if ($majorByCode.ContainsKey($code)) {
		throw "高阶材料包含重复 code：$code"
	}
	if ($sourceNames.ContainsKey($materialName)) {
		throw "材料名称重复：$materialName"
	}
	$itemId = "item_realm_material_b2_m$code"
	Add-Unique $itemId 'item_id' $allItemIds
	$record = [pscustomobject]@{
		Code = $code
		CodeNumber = $codeNumber
		MaterialName = $materialName
		ItemId = $itemId
	}
	$majorByCode.Add($code, $record)
	$sourceNames.Add($materialName, $true)
	[void]$majorRecords.Add($record)
}
for ($codeNumber = 1; $codeNumber -le 32; $codeNumber++) {
	$code = $codeNumber.ToString('000')
	if (-not $majorByCode.ContainsKey($code)) {
		throw "高阶材料缺少 code：$code"
	}
}

$recipeGroups = @{}
$recipeRecords = New-Object 'System.Collections.Generic.List[object]'
foreach ($row in $recipeRows) {
	$pathId = [string]$row.path_id
	$pathName = [string]$row.path_name
	$targetRank = Convert-ToInteger $row.target_realm_rank 'recipe.target_realm_rank'
	$targetRealmId = [string]$row.target_realm_id
	$recipeIndex = Convert-ToInteger $row.recipe_index 'recipe.recipe_index'
	$code = [string]$row.material_code

	if (-not $pathById.ContainsKey($pathId)) {
		throw "配方引用了不存在的 path_id：$pathId"
	}
	$path = $pathById[$pathId]
	if ($pathName -cne $path.DisplayName) {
		throw "配方 $pathId 的 path_name 与路径表不匹配。"
	}
	if (-not $realmByRank.ContainsKey($targetRank)) {
		throw "配方 $pathId 引用了不存在的目标境界 rank：$targetRank"
	}
	$realm = $realmByRank[$targetRank]
	if ($targetRealmId -cne $realm.RealmId) {
		throw "配方 $pathId 的 target_realm_id 与 rank 不匹配。"
	}
	if ($targetRank -lt 1 -or $targetRank -gt $path.MaxRealmRank) {
		throw "配方 $pathId 的目标境界超过路径上限。"
	}
	if ($recipeIndex -lt 1) {
		throw "配方 recipe_index 必须为正数：$recipeIndex"
	}
	if (-not $majorByCode.ContainsKey($code)) {
		throw "配方引用了不存在的高阶材料 code：$code"
	}

	$recipeId = "recipe_b2_$($pathId.Substring(5))_r$targetRank"
	Assert-Identifier $recipeId 'recipe_id'
	$groupKey = "$pathId|$targetRank"
	if (-not $recipeGroups.ContainsKey($groupKey)) {
		$recipeGroups.Add($groupKey, (New-Object 'System.Collections.Generic.List[object]'))
	}
	$record = [pscustomobject]@{
		RecipeId = $recipeId
		PathId = $pathId
		PathSort = $path.SortOrder
		TargetRealmId = $realm.RealmId
		TargetRank = $targetRank
		RecipeIndex = $recipeIndex
		MaterialCode = $code
		MaterialItemId = $majorByCode[$code].ItemId
		GroupKey = $groupKey
	}
	[void]$recipeGroups[$groupKey].Add($record)
	[void]$recipeRecords.Add($record)
}

if ($recipeGroups.Count -ne 12) {
	throw "大突破必须包含恰好 12 个配方，实际为 $($recipeGroups.Count)。"
}
foreach ($groupKey in @($recipeGroups.Keys)) {
	$entries = @($recipeGroups[$groupKey].ToArray())
	if ($entries.Count -lt 3 -or $entries.Count -gt 4) {
		throw "配方 $groupKey 必须包含 3 或 4 项，实际为 $($entries.Count)。"
	}
	$seenIndexes = @{}
	foreach ($entry in $entries) {
		if ($seenIndexes.ContainsKey($entry.RecipeIndex)) {
			throw "配方 $groupKey 的 recipe_index 重复：$($entry.RecipeIndex)"
		}
		$seenIndexes.Add($entry.RecipeIndex, $true)
	}
	for ($expectedIndex = 1; $expectedIndex -le $entries.Count; $expectedIndex++) {
		if (-not $seenIndexes.ContainsKey($expectedIndex)) {
			throw "配方 $groupKey 缺少 recipe_index=$expectedIndex"
		}
	}
}

$minorSorted = @($minorRecords.ToArray() | Sort-Object PathSort, RealmRank, MaterialKey)
$majorSorted = @($majorRecords.ToArray() | Sort-Object CodeNumber)
$recipeSorted = @($recipeRecords.ToArray() | Sort-Object PathSort, TargetRank, RecipeIndex, MaterialCode)

$minorDefinitionRows = New-Object 'System.Collections.Generic.List[object]'
$minorRequirementRows = New-Object 'System.Collections.Generic.List[object]'
$mapRows = New-Object 'System.Collections.Generic.List[object]'
$minorOrdinal = 0
foreach ($record in $minorSorted) {
	$minorOrdinal++
	[void]$minorDefinitionRows.Add([pscustomobject]@{
		item_id = $record.ItemId
		display_name = $record.MaterialName
		item_category = 'breakthrough_material'
		is_stackable = 'true'
		max_stack = 99
		container_capacity = 0
		content_chapter_ids = ''
		description = $record.MaterialName
	})
	[void]$minorRequirementRows.Add([pscustomobject]@{
		path_id = $record.PathId
		realm_id = $record.RealmId
		material_item_id = $record.ItemId
		quantity = 1
		sort_order = 1000 + $minorOrdinal
	})
	[void]$mapRows.Add([pscustomobject]@{
		source_kind = 'minor'
		source_key = $record.MaterialKey
		source_name = $record.MaterialName
		item_id = $record.ItemId
		sort_order = 1000 + $minorOrdinal
	})
}

$majorDefinitionRows = New-Object 'System.Collections.Generic.List[object]'
$majorOrdinal = 0
foreach ($record in $majorSorted) {
	$majorOrdinal++
	[void]$majorDefinitionRows.Add([pscustomobject]@{
		item_id = $record.ItemId
		display_name = $record.MaterialName
		item_category = 'realm_breakthrough_material'
		is_stackable = 'true'
		max_stack = 99
		container_capacity = 0
		content_chapter_ids = ''
		description = $record.MaterialName
	})
	[void]$mapRows.Add([pscustomobject]@{
		source_kind = 'major'
		source_key = $record.Code
		source_name = $record.MaterialName
		item_id = $record.ItemId
		sort_order = 2000 + $majorOrdinal
	})
}

$recipeEntryRows = New-Object 'System.Collections.Generic.List[object]'
$recipeOrdinal = 0
foreach ($record in $recipeSorted) {
	$recipeOrdinal++
	[void]$recipeEntryRows.Add([pscustomobject]@{
		recipe_id = $record.RecipeId
		path_id = $record.PathId
		target_realm_id = $record.TargetRealmId
		recipe_index = $record.RecipeIndex
		material_item_id = $record.MaterialItemId
		quantity = 1
		sort_order = 1000 + $recipeOrdinal
	})
}

$outputNames = @(
	'minor_breakthrough_material_definitions.csv',
	'major_breakthrough_material_definitions.csv',
	'minor_breakthrough_requirements.csv',
	'major_breakthrough_recipe_entries.csv',
	'material_id_map.csv'
)
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$outputTexts = @{
	'minor_breakthrough_material_definitions.csv' = Convert-ToRfc4180Csv @(
		'item_id', 'display_name', 'item_category', 'is_stackable', 'max_stack',
		'container_capacity', 'content_chapter_ids', 'description'
	) $minorDefinitionRows.ToArray()
	'major_breakthrough_material_definitions.csv' = Convert-ToRfc4180Csv @(
		'item_id', 'display_name', 'item_category', 'is_stackable', 'max_stack',
		'container_capacity', 'content_chapter_ids', 'description'
	) $majorDefinitionRows.ToArray()
	'minor_breakthrough_requirements.csv' = Convert-ToRfc4180Csv @(
		'path_id', 'realm_id', 'material_item_id', 'quantity', 'sort_order'
	) $minorRequirementRows.ToArray()
	'major_breakthrough_recipe_entries.csv' = Convert-ToRfc4180Csv @(
		'recipe_id', 'path_id', 'target_realm_id', 'recipe_index',
		'material_item_id', 'quantity', 'sort_order'
	) $recipeEntryRows.ToArray()
	'material_id_map.csv' = Convert-ToRfc4180Csv @(
		'source_kind', 'source_key', 'source_name', 'item_id', 'sort_order'
	) $mapRows.ToArray()
}

if (Test-Path -LiteralPath $OutputDir -PathType Leaf) {
	throw "OutputDir 不是目录：$OutputDir"
}
if (-not (Test-Path -LiteralPath $OutputDir -PathType Container)) {
	New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
}

$stageDirectory = Join-Path $OutputDir ('.batch2_materials_stage_' + [Guid]::NewGuid().ToString('N'))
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
		Move-Item -LiteralPath $stagedPaths[$name] `
			-Destination (Join-Path $OutputDir $name) -Force
	}
} finally {
	if (Test-Path -LiteralPath $stageDirectory -PathType Container) {
		Remove-Item -LiteralPath $stageDirectory -Recurse -Force
	}
}

Write-Output "Generated batch 2A materials: $OutputDir"
