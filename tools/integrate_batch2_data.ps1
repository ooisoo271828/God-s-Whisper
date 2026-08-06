
[CmdletBinding()]
param(
	[string]$FormalDataDir,
	[string]$CandidateDir,
	[string]$ManifestPath
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $scriptRoot

function Get-FullPath {
	param([string]$Path)

	if ([IO.Path]::IsPathRooted($Path)) {
		return [IO.Path]::GetFullPath($Path)
	}

	return [IO.Path]::GetFullPath((Join-Path (Get-Location).Path $Path))
}

if ([string]::IsNullOrWhiteSpace($FormalDataDir)) {
	$FormalDataDir = Join-Path $repoRoot 'data/tables'
}
if ([string]::IsNullOrWhiteSpace($CandidateDir)) {
	$CandidateDir = Join-Path $repoRoot 'data/generated/batch2'
}
if ([string]::IsNullOrWhiteSpace($ManifestPath)) {
	$ManifestPath = Join-Path $repoRoot 'data/data_manifest.json'
}

$FormalDataDir = Get-FullPath $FormalDataDir
$CandidateDir = Get-FullPath $CandidateDir
$ManifestPath = Get-FullPath $ManifestPath

function Assert-Directory {
	param([string]$Path, [string]$Label)

	if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
		throw "$Label 不存在或不是目录：$Path"
	}
}

function Assert-File {
	param([string]$Path, [string]$Label)

	if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
		throw "$Label 不存在：$Path"
	}
}

function Read-ValidatedCsv {
	param(
		[string]$Path,
		[string]$Label,
		[string[]]$RequiredColumns,
		[string[]]$AllowEmptyColumns = @()
	)


	Assert-File $Path $Label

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
		throw "$Label 表头列数不匹配。"
	}

	for ($i = 0; $i -lt $RequiredColumns.Count; $i++) {
		if ($actualColumns[$i] -cne $RequiredColumns[$i]) {
			throw "$Label 表头不匹配：需要 '$($RequiredColumns[$i])'，实际为 '$($actualColumns[$i])'。"
		}
	}

	$rowNumber = 1
	foreach ($row in $rows) {
		foreach ($column in $RequiredColumns) {
			if ($AllowEmptyColumns -contains $column) {
				continue
			}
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

function Assert-DefinitionId {
	param([string]$Value, [string]$Label)

	if ([string]::IsNullOrWhiteSpace($Value) -or
		$Value.Length -gt 96 -or

		$Value -notmatch '^[a-z][a-z0-9_]*$' -or
		$Value.StartsWith('_') -or
		$Value.EndsWith('_') -or
		$Value.Contains('__')) {
		throw "$Label 不是合法定义 ID：$Value"
	}
}

function Assert-UniqueIds {
	param(
		[object[]]$Rows,
		[string]$Column,
		[string]$Label
	)

	$seen = @{}
	foreach ($row in $Rows) {
		$id = [string]$row.$Column
		Assert-DefinitionId $id "$Label.$Column"
		if ($seen.ContainsKey($id)) {
			throw "$Label 包含重复主键：$id"
		}
		$seen.Add($id, $true)
	}
}

function Assert-UniqueCompositeKeys {
	param(
		[object[]]$Rows,
		[string[]]$Columns,
		[string]$Label
	)

	$seen = @{}
	foreach ($row in $Rows) {
		$parts = New-Object 'System.Collections.Generic.List[string]'
		foreach ($column in $Columns) {
			[void]$parts.Add([string]$row.$column)
		}
		$key = [string]::Join('|', $parts.ToArray())
		if ($seen.ContainsKey($key)) {
			throw "$Label 包含重复主键：$key"
		}
		$seen.Add($key, $true)
	}
}

function Merge-DefinitionRows {
	param(
		[object[]]$FormalRows,
		[object[]]$CandidateRows,
		[string]$KeyColumn,
		[string]$Label
	)

	$candidateKeys = @{}
	foreach ($row in $CandidateRows) {
		$key = [string]$row.$KeyColumn
		if ($candidateKeys.ContainsKey($key)) {
			throw "$Label 候选包含重复主键：$key"

		}
		$candidateKeys.Add($key, $true)
	}

	$result = New-Object 'System.Collections.Generic.List[object]'
	foreach ($row in $FormalRows) {
		if (-not $candidateKeys.ContainsKey([string]$row.$KeyColumn)) {
			[void]$result.Add($row)
		}
	}
	foreach ($row in $CandidateRows) {
		[void]$result.Add($row)
	}

	return $result.ToArray()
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

function Get-PipeValues {
	param([string]$Value, [string]$Label)

	if ([string]::IsNullOrWhiteSpace($Value)) {
		return @()

	}

	$parts = $Value.Split('|')
	$result = New-Object 'System.Collections.Generic.List[string]'
	foreach ($part in $parts) {
		if ([string]::IsNullOrWhiteSpace($part)) {
			throw "$Label 包含空引用。"
		}
		[void]$result.Add($part)
	}
	return $result.ToArray()
}

function Assert-Reference {
	param(
		[hashtable]$TargetIds,
		[string]$Value,
		[string]$Label
	)

	if (-not $TargetIds.ContainsKey($Value)) {
		throw "$Label 引用了不存在的 ID：$Value"
	}
}

function ConvertTo-StableValue {
	param([object]$Value)

	if ($null -eq $Value) {
		return $null
	}
	if ($Value -is [string] -or
		$Value -is [bool] -or
		$Value -is [byte] -or
		$Value -is [int16] -or
		$Value -is [int32] -or
		$Value -is [int64] -or
		$Value -is [decimal] -or
		$Value -is [double]) {
		return $Value
	}

	if ($Value -is [System.Collections.IDictionary]) {
		$result = [ordered]@{}
		foreach ($key in $Value.Keys) {
			$result[[string]$key] = ConvertTo-StableValue $Value[$key]
		}
		return $result
	}

	if ($Value -is [System.Collections.IEnumerable]) {
		$list = New-Object 'System.Collections.Generic.List[object]'
		foreach ($item in $Value) {
			[void]$list.Add((ConvertTo-StableValue $item))
		}
		return ,$list.ToArray()
	}

	$result = [ordered]@{}
	foreach ($property in $Value.PSObject.Properties) {

		$result[$property.Name] = ConvertTo-StableValue $property.Value
	}
	return $result
}

function Normalize-ManifestArrays {
	param([object]$Manifest)

	$Manifest.files = @($Manifest.files)
	foreach ($entry in $Manifest.files) {
		if ([string]$entry.format -cne 'csv') {
			continue
		}
		$entry.columns = @($entry.columns)
		$entry.primary_key = @($entry.primary_key)
		$references = @()
		if ($null -ne $entry.references) {
			$references = @($entry.references)
		}
		$entry.references = $references
		foreach ($column in $entry.columns) {
			if ($column.PSObject.Properties.Name -contains 'allowed_values') {
				$column.allowed_values = @($column.allowed_values)
			}
		}
		foreach ($reference in $entry.references) {
			$reference.source_columns = @($reference.source_columns)
			$reference.target_columns = @($reference.target_columns)
		}
	}
}

function New-ManifestColumn {
	param(
		[string]$Name,
		[string]$Type,
		[Nullable[int]]$Min,
		[Nullable[int]]$Max,
		[string[]]$AllowedValues
	)

	$result = [ordered]@{
		name = $Name
		type = $Type
	}
	if ($null -ne $Min) {
		$result.min = [int]$Min
	}
	if ($null -ne $Max) {
		$result.max = [int]$Max
	}
	if ($null -ne $AllowedValues) {
		$result.allowed_values = @($AllowedValues)
	}
	return $result
}

function New-ManifestReference {
	param(
		[string[]]$SourceColumns,
		[string]$TargetFileId,
		[string[]]$TargetColumns
	)

	return [ordered]@{
		source_columns = @($SourceColumns)
		target_file_id = $TargetFileId
		target_columns = @($TargetColumns)
	}
}

function New-ManifestDefinition {
	param(
		[string]$Id,
		[string]$Path,
		[int]$LoadOrder,
		[object[]]$Columns,
		[string[]]$PrimaryKey,
		[object[]]$References
	)

	return [ordered]@{
		id = $Id
		path = $Path
		format = 'csv'
		schema_version = 1
		load_order = $LoadOrder

		sha256 = ''
		columns = @($Columns)
		primary_key = @($PrimaryKey)
		references = @($References)
	}
}

function Assert-ManifestDefinition {
	param(
		[object]$Entry,
		[object]$Expected
	)

	if ([string]$Entry.id -cne [string]$Expected.id -or
		[int]$Entry.load_order -ne [int]$Expected.load_order -or
		[int]$Entry.schema_version -ne 1 -or
		[string]$Entry.format -cne 'csv') {
		throw "manifest 定义元数据不匹配：$($Expected.id)"
	}

	$actualColumns = @($Entry.columns | ForEach-Object { [string]$_.name })
	$expectedColumns = @($Expected.columns | ForEach-Object { [string]$_.name })
	if ([string]::Join(',', $actualColumns) -cne [string]::Join(',', $expectedColumns)) {
		throw "manifest 列定义不匹配：$($Expected.id)"
	}

	$actualTypes = @($Entry.columns | ForEach-Object { [string]$_.type })
	$expectedTypes = @($Expected.columns | ForEach-Object { [string]$_.type })
	if ([string]::Join(',', $actualTypes) -cne [string]::Join(',', $expectedTypes)) {
		throw "manifest 列类型不匹配：$($Expected.id)"
	}

	$actualPrimaryKey = @($Entry.primary_key | ForEach-Object { [string]$_ })
	$expectedPrimaryKey = @($Expected.primary_key | ForEach-Object { [string]$_ })
	if ([string]::Join(',', $actualPrimaryKey) -cne [string]::Join(',', $expectedPrimaryKey)) {
		throw "manifest 主键不匹配：$($Expected.id)"
	}

	$actualRefs = @($Entry.references)
	$expectedRefs = @($Expected.references)
	if ($actualRefs.Count -ne $expectedRefs.Count) {
		throw "manifest 外键数量不匹配：$($Expected.id)"
	}
	for ($i = 0; $i -lt $expectedRefs.Count; $i++) {
		$actualSource = [string]::Join(',', @($actualRefs[$i].source_columns))
		$expectedSource = [string]::Join(',', @($expectedRefs[$i].source_columns))
		$actualTarget = [string]$actualRefs[$i].target_file_id
		$expectedTarget = [string]$expectedRefs[$i].target_file_id
		$actualTargetColumns = [string]::Join(',', @($actualRefs[$i].target_columns))
		$expectedTargetColumns = [string]::Join(',', @($expectedRefs[$i].target_columns))
		if ($actualSource -cne $expectedSource -or
			$actualTarget -cne $expectedTarget -or
			$actualTargetColumns -cne $expectedTargetColumns) {
			throw "manifest 外键不匹配：$($Expected.id)"
		}
	}
}

function Resolve-ManifestFilePath {
	param(

		[string]$ManifestFilePath,
		[string]$ManifestPathValue
	)

	$tablePrefix = 'res://data/tables/'
	if ($ManifestPathValue.StartsWith($tablePrefix, [StringComparison]::OrdinalIgnoreCase)) {
		$relative = $ManifestPathValue.Substring($tablePrefix.Length).Replace('/', '\')
		return [IO.Path]::GetFullPath((Join-Path $FormalDataDir $relative))
	}

	if ($ManifestPathValue.StartsWith('res://', [StringComparison]::OrdinalIgnoreCase)) {
		$relative = $ManifestPathValue.Substring(6).Replace('/', '\')
		return [IO.Path]::GetFullPath((Join-Path $repoRoot $relative))
	}

	$manifestDirectory = Split-Path -Parent $ManifestFilePath
	return [IO.Path]::GetFullPath((Join-Path $manifestDirectory $ManifestPathValue))
}

Assert-Directory $FormalDataDir '正式数据目录'
Assert-Directory $CandidateDir '候选数据目录'
Assert-File $ManifestPath 'manifest'

$pathRows = @(Read-ValidatedCsv (Join-Path $FormalDataDir 'paths.csv') 'paths.csv' @(
	'path_id', 'display_name', 'max_realm_id', 'sort_order'
))
$realmRows = @(Read-ValidatedCsv (Join-Path $FormalDataDir 'realms.csv') 'realms.csv' @(
	'realm_id', 'display_name', 'rank', 'sort_order'
))

if ($pathRows.Count -ne 6) {
	throw "paths.csv 必须包含恰好 6 行，实际为 $($pathRows.Count)。"
}
if ($realmRows.Count -ne 4) {
	throw "realms.csv 必须包含恰好 4 行，实际为 $($realmRows.Count)。"
}

$pathIds = @{}
$realmIds = @{}
foreach ($row in $pathRows) {
	Assert-DefinitionId ([string]$row.path_id) 'paths.path_id'
	if ($pathIds.ContainsKey([string]$row.path_id)) {
		throw "paths.csv 包含重复 path_id：$($row.path_id)"
	}
	$pathIds.Add([string]$row.path_id, $true)
}
foreach ($row in $realmRows) {
	Assert-DefinitionId ([string]$row.realm_id) 'realms.realm_id'
	if ($realmIds.ContainsKey([string]$row.realm_id)) {
		throw "realms.csv 包含重复 realm_id：$($row.realm_id)"
	}
	$realmIds.Add([string]$row.realm_id, $true)
}

$definitionHeaders = @(
	'item_id', 'display_name', 'item_category', 'is_stackable', 'max_stack',
	'container_capacity', 'content_chapter_ids', 'description'
)
$techniqueHeaders = @(
	'technique_id', 'display_name', 'realm_id', 'compatible_path_ids',

	'chapter_count', 'sort_order'
)
$chapterHeaders = @(
	'chapter_id', 'technique_id', 'volume_index', 'chapter_index',
	'display_name', 'sort_order'
)
$stageHeaders = @(
	'pool_id', 'path_id', 'target_realm_id', 'pool_index', 'book_item_id',
	'technique_id', 'origin', 'sort_order'
)
$minorHeaders = @(
	'path_id', 'realm_id', 'material_item_id', 'quantity', 'sort_order'
)
$majorHeaders = @(
	'recipe_id', 'path_id', 'target_realm_id', 'recipe_index',
	'material_item_id', 'quantity', 'sort_order'
)

$candidateTechniqueRows = @(Read-ValidatedCsv `
	(Join-Path $CandidateDir 'technique_definitions.csv') `
	'候选 technique_definitions.csv' $techniqueHeaders)
$candidateChapterRows = @(Read-ValidatedCsv `
	(Join-Path $CandidateDir 'technique_chapters.csv') `
	'候选 technique_chapters.csv' $chapterHeaders)
$candidateBookItemRows = @(Read-ValidatedCsv `
	(Join-Path $CandidateDir 'item_definitions.csv') `
	'候选书籍 item_definitions.csv' $definitionHeaders @('content_chapter_ids'))
$candidateMinorItemRows = @(Read-ValidatedCsv `
	(Join-Path $CandidateDir 'minor_breakthrough_material_definitions.csv') `
	'候选小突破材料定义' $definitionHeaders @('content_chapter_ids'))
$candidateMajorItemRows = @(Read-ValidatedCsv `
	(Join-Path $CandidateDir 'major_breakthrough_material_definitions.csv') `
	'候选高阶材料定义' $definitionHeaders @('content_chapter_ids'))
$candidateStageRows = @(Read-ValidatedCsv `
	(Join-Path $CandidateDir 'stage_book_pool_entries.csv') `
	'候选 stage_book_pool_entries.csv' $stageHeaders)
$candidateMinorRows = @(Read-ValidatedCsv `
	(Join-Path $CandidateDir 'minor_breakthrough_requirements.csv') `
	'候选 minor_breakthrough_requirements.csv' $minorHeaders)
$candidateMajorRows = @(Read-ValidatedCsv `
	(Join-Path $CandidateDir 'major_breakthrough_recipe_entries.csv') `
	'候选 major_breakthrough_recipe_entries.csv' $majorHeaders)

$expectedCandidateCounts = @{
	techniques = 124
	chapters = 124
	books = 124
	minor_items = 12
	major_items = 32
	stage = 120
	minor = 12
	major = 42
}
if ($candidateTechniqueRows.Count -ne $expectedCandidateCounts.techniques) {
	throw "候选 technique_definitions.csv 行数错误：$($candidateTechniqueRows.Count)"
}
if ($candidateChapterRows.Count -ne $expectedCandidateCounts.chapters) {
	throw "候选 technique_chapters.csv 行数错误：$($candidateChapterRows.Count)"
}
if ($candidateBookItemRows.Count -ne $expectedCandidateCounts.books) {

	throw "候选书籍 item_definitions.csv 行数错误：$($candidateBookItemRows.Count)"
}
if ($candidateMinorItemRows.Count -ne $expectedCandidateCounts.minor_items) {
	throw "候选小突破材料定义行数错误：$($candidateMinorItemRows.Count)"
}
if ($candidateMajorItemRows.Count -ne $expectedCandidateCounts.major_items) {
	throw "候选高阶材料定义行数错误：$($candidateMajorItemRows.Count)"
}
if ($candidateStageRows.Count -ne $expectedCandidateCounts.stage) {
	throw "候选 stage_book_pool_entries.csv 行数错误：$($candidateStageRows.Count)"
}
if ($candidateMinorRows.Count -ne $expectedCandidateCounts.minor) {
	throw "候选 minor_breakthrough_requirements.csv 行数错误：$($candidateMinorRows.Count)"
}
if ($candidateMajorRows.Count -ne $expectedCandidateCounts.major) {
	throw "候选 major_breakthrough_recipe_entries.csv 行数错误：$($candidateMajorRows.Count)"
}

$candidateItemRows = @($candidateBookItemRows + $candidateMinorItemRows + $candidateMajorItemRows)
Assert-UniqueIds $candidateTechniqueRows 'technique_id' '候选 techniques'
Assert-UniqueIds $candidateChapterRows 'chapter_id' '候选 chapters'
Assert-UniqueIds $candidateItemRows 'item_id' '候选 items'
Assert-UniqueCompositeKeys $candidateStageRows @('pool_id', 'pool_index') '候选 stage pool entries'
Assert-UniqueCompositeKeys $candidateMinorRows @('path_id', 'realm_id') '候选 minor requirements'
Assert-UniqueCompositeKeys $candidateMajorRows @('recipe_id', 'recipe_index') '候选 major recipe entries'

$formalTechniqueRows = @(Read-ValidatedCsv `
	(Join-Path $FormalDataDir 'technique_definitions.csv') `
	'正式 technique_definitions.csv' $techniqueHeaders)
$formalChapterRows = @(Read-ValidatedCsv `
	(Join-Path $FormalDataDir 'technique_chapters.csv') `
	'正式 technique_chapters.csv' $chapterHeaders)
$formalItemRows = @(Read-ValidatedCsv `
	(Join-Path $FormalDataDir 'item_definitions.csv') `
	'正式 item_definitions.csv' $definitionHeaders @('content_chapter_ids'))

$techniqueRows = @(Merge-DefinitionRows $formalTechniqueRows $candidateTechniqueRows 'technique_id' 'technique_definitions')
$chapterRows = @(Merge-DefinitionRows $formalChapterRows $candidateChapterRows 'chapter_id' 'technique_chapters')
$itemRows = @(Merge-DefinitionRows $formalItemRows $candidateItemRows 'item_id' 'item_definitions')

if ($techniqueRows.Count -ne 130) {
	throw "合并后 technique_definitions.csv 必须为 130 行，实际为 $($techniqueRows.Count)"
}
if ($chapterRows.Count -ne 137) {
	throw "合并后 technique_chapters.csv 必须为 137 行，实际为 $($chapterRows.Count)"
}
if ($itemRows.Count -ne 182) {
	throw "合并后 item_definitions.csv 必须为 182 行，实际为 $($itemRows.Count)"
}

Assert-UniqueIds $techniqueRows 'technique_id' '合并 techniques'
Assert-UniqueIds $chapterRows 'chapter_id' '合并 chapters'
Assert-UniqueIds $itemRows 'item_id' '合并 items'

$techniqueIds = @{}
$chapterIds = @{}
$itemIds = @{}
foreach ($row in $techniqueRows) {

	$techniqueIds.Add([string]$row.technique_id, $true)
	Assert-Reference $realmIds ([string]$row.realm_id) "technique $($row.technique_id).realm_id"
	foreach ($pathId in @(Get-PipeValues ([string]$row.compatible_path_ids) "technique $($row.technique_id).compatible_path_ids")) {
		Assert-Reference $pathIds $pathId "technique $($row.technique_id).compatible_path_ids"
	}
	if ((Convert-ToInteger ([string]$row.chapter_count) 'technique.chapter_count') -lt 1) {
		throw "technique.chapter_count 必须大于等于 1：$($row.technique_id)"
	}
}
foreach ($row in $chapterRows) {
	$chapterIds.Add([string]$row.chapter_id, $true)
	Assert-Reference $techniqueIds ([string]$row.technique_id) "chapter $($row.chapter_id).technique_id"
}
foreach ($row in $itemRows) {
	$itemIds.Add([string]$row.item_id, $true)
	foreach ($chapterId in @(Get-PipeValues ([string]$row.content_chapter_ids) "item $($row.item_id).content_chapter_ids")) {
		Assert-Reference $chapterIds $chapterId "item $($row.item_id).content_chapter_ids"
	}
}

foreach ($row in $candidateBookItemRows) {
	if ([string]$row.item_category -cne 'technique_manual' -or
		[string]$row.is_stackable -cne 'false' -or
		[string]$row.max_stack -cne '1') {
		throw "候选书籍 item 定义语义错误：$($row.item_id)"
	}
}
foreach ($row in $candidateMinorItemRows) {
	if ([string]$row.item_category -cne 'breakthrough_material' -or
		[string]$row.is_stackable -cne 'true' -or
		[string]$row.max_stack -cne '99') {
		throw "候选小突破材料 item 定义语义错误：$($row.item_id)"
	}
}
foreach ($row in $candidateMajorItemRows) {
	if ([string]$row.item_category -cne 'realm_breakthrough_material' -or
		[string]$row.is_stackable -cne 'true' -or
		[string]$row.max_stack -cne '99') {
		throw "候选高阶材料 item 定义语义错误：$($row.item_id)"
	}
}

$poolGroups = @{}
foreach ($row in $candidateStageRows) {
	$poolId = [string]$row.pool_id
	$poolKey = "$poolId|$([string]$row.path_id)|$([string]$row.target_realm_id)"
	Assert-Reference $pathIds ([string]$row.path_id) "stage pool $poolId.path_id"
	Assert-Reference $realmIds ([string]$row.target_realm_id) "stage pool $poolId.target_realm_id"
	Assert-Reference $itemIds ([string]$row.book_item_id) "stage pool $poolId.book_item_id"
	Assert-Reference $techniqueIds ([string]$row.technique_id) "stage pool $poolId.technique_id"
	if ([string]$row.origin -cne 'path' -and [string]$row.origin -cne 'shared') {
		throw "stage pool origin 无效：$($row.origin)"
	}
	$poolIndex = Convert-ToInteger ([string]$row.pool_index) 'stage.pool_index'
	if ($poolIndex -lt 1 -or $poolIndex -gt 10) {
		throw "stage pool pool_index 必须为 1..10：$poolId"
	}
	if (-not $poolGroups.ContainsKey($poolKey)) {
		$poolGroups.Add($poolKey, (New-Object 'System.Collections.Generic.List[object]'))
	}

	[void]$poolGroups[$poolKey].Add($row)
}
if ($poolGroups.Count -ne 12) {
	throw "stage pool 必须包含 12 个 pool，实际为 $($poolGroups.Count)"
}
foreach ($poolKey in $poolGroups.Keys) {
	$entries = @($poolGroups[$poolKey].ToArray())
	if ($entries.Count -ne 10) {
		throw "stage pool $poolKey 必须包含 10 行，实际为 $($entries.Count)"
	}
	$indexSet = @{}
	$pathCount = 0
	$sharedCount = 0
	foreach ($entry in $entries) {
		$index = [int]$entry.pool_index
		if ($indexSet.ContainsKey($index)) {
			throw "stage pool $poolKey 的 pool_index 重复：$index"
		}
		$indexSet.Add($index, $true)
		if ([string]$entry.origin -ceq 'path') {
			$pathCount++
		} else {
			$sharedCount++
		}
	}
	for ($index = 1; $index -le 10; $index++) {
		if (-not $indexSet.ContainsKey($index)) {
			throw "stage pool $poolKey 缺少 pool_index=$index"
		}
	}
	if ($pathCount -ne 6 -or $sharedCount -ne 4) {
		throw "stage pool $poolKey 必须包含 6 path 和 4 shared"
	}
}

$minorKeys = @{}
foreach ($row in $candidateMinorRows) {
	$key = "$([string]$row.path_id)|$([string]$row.realm_id)"
	Assert-Reference $pathIds ([string]$row.path_id) "minor requirement.path_id"
	Assert-Reference $realmIds ([string]$row.realm_id) "minor requirement.realm_id"
	Assert-Reference $itemIds ([string]$row.material_item_id) "minor requirement.material_item_id"
	if ((Convert-ToInteger ([string]$row.quantity) 'minor requirement.quantity') -lt 1) {
		throw "minor requirement.quantity 必须大于等于 1：$key"
	}
	if ($minorKeys.ContainsKey($key)) {
		throw "minor requirements 主键重复：$key"
	}
	$minorKeys.Add($key, $true)
}
if ($minorKeys.Count -ne 12) {
	throw "minor requirements 必须包含 12 个关系，实际为 $($minorKeys.Count)"
}

$recipeGroups = @{}
foreach ($row in $candidateMajorRows) {
	$recipeId = [string]$row.recipe_id
	Assert-DefinitionId $recipeId 'major recipe.recipe_id'
	Assert-Reference $pathIds ([string]$row.path_id) "major recipe $recipeId.path_id"
	Assert-Reference $realmIds ([string]$row.target_realm_id) "major recipe $recipeId.target_realm_id"
	Assert-Reference $itemIds ([string]$row.material_item_id) "major recipe $recipeId.material_item_id"

	$index = Convert-ToInteger ([string]$row.recipe_index) 'major recipe.recipe_index'
	if ($index -lt 1) {
		throw "major recipe.recipe_index 必须大于等于 1：$recipeId"
	}
	if ((Convert-ToInteger ([string]$row.quantity) 'major recipe.quantity') -lt 1) {
		throw "major recipe.quantity 必须大于等于 1：$recipeId"
	}
	if (-not $recipeGroups.ContainsKey($recipeId)) {
		$recipeGroups.Add($recipeId, (New-Object 'System.Collections.Generic.List[int]'))
	}
	[void]$recipeGroups[$recipeId].Add($index)
}
if ($recipeGroups.Count -ne 12) {
	throw "major recipes 必须包含 12 个配方，实际为 $($recipeGroups.Count)"
}
foreach ($recipeId in $recipeGroups.Keys) {
	$indices = @($recipeGroups[$recipeId].ToArray() | Sort-Object)
	if ($indices.Count -lt 3 -or $indices.Count -gt 4) {
		throw "配方 $recipeId 必须包含 3 或 4 项"
	}
	for ($index = 1; $index -le $indices.Count; $index++) {
		if ($indices[$index - 1] -ne $index) {
			throw "配方 $recipeId 的序号不连续"
		}
	}
}

$manifestObject = $null
try {
	$manifestObject = Get-Content -Raw -LiteralPath $ManifestPath -Encoding UTF8 |
		ConvertFrom-Json
} catch {
	throw "manifest 不是有效 JSON：$($_.Exception.Message)"
}
Normalize-ManifestArrays $manifestObject
if ($null -eq $manifestObject.files) {
	throw 'manifest 缺少 files 数组。'
}

$newDefinitions = @(
	New-ManifestDefinition 'stage_book_pool_entries' 'res://data/tables/stage_book_pool_entries.csv' 55 @(
		(New-ManifestColumn 'pool_id' 'definition_id' $null $null $null)
		(New-ManifestColumn 'path_id' 'definition_id' $null $null $null)
		(New-ManifestColumn 'target_realm_id' 'definition_id' $null $null $null)
		(New-ManifestColumn 'pool_index' 'int' 1 10 $null)
		(New-ManifestColumn 'book_item_id' 'definition_id' $null $null $null)
		(New-ManifestColumn 'technique_id' 'definition_id' $null $null $null)
		(New-ManifestColumn 'origin' 'string' $null $null @('path', 'shared'))
		(New-ManifestColumn 'sort_order' 'int' 0 $null $null)
	) @('pool_id', 'pool_index') @(
		(New-ManifestReference @('path_id') 'paths' @('path_id'))
		(New-ManifestReference @('target_realm_id') 'realms' @('realm_id'))
		(New-ManifestReference @('book_item_id') 'item_definitions' @('item_id'))
		(New-ManifestReference @('technique_id') 'technique_definitions' @('technique_id'))
	)
	New-ManifestDefinition 'minor_breakthrough_requirements' 'res://data/tables/minor_breakthrough_requirements.csv' 56 @(
		(New-ManifestColumn 'path_id' 'definition_id' $null $null $null)
		(New-ManifestColumn 'realm_id' 'definition_id' $null $null $null)
		(New-ManifestColumn 'material_item_id' 'definition_id' $null $null $null)
		(New-ManifestColumn 'quantity' 'int' 1 $null $null)
		(New-ManifestColumn 'sort_order' 'int' 0 $null $null)

	) @('path_id', 'realm_id') @(
		(New-ManifestReference @('path_id') 'paths' @('path_id'))
		(New-ManifestReference @('realm_id') 'realms' @('realm_id'))
		(New-ManifestReference @('material_item_id') 'item_definitions' @('item_id'))
	)
	New-ManifestDefinition 'major_breakthrough_recipe_entries' 'res://data/tables/major_breakthrough_recipe_entries.csv' 57 @(
		(New-ManifestColumn 'recipe_id' 'definition_id' $null $null $null)
		(New-ManifestColumn 'path_id' 'definition_id' $null $null $null)
		(New-ManifestColumn 'target_realm_id' 'definition_id' $null $null $null)
		(New-ManifestColumn 'recipe_index' 'int' 1 $null $null)
		(New-ManifestColumn 'material_item_id' 'definition_id' $null $null $null)
		(New-ManifestColumn 'quantity' 'int' 1 $null $null)
		(New-ManifestColumn 'sort_order' 'int' 0 $null $null)
	) @('recipe_id', 'recipe_index') @(
		(New-ManifestReference @('path_id') 'paths' @('path_id'))
		(New-ManifestReference @('target_realm_id') 'realms' @('realm_id'))
		(New-ManifestReference @('material_item_id') 'item_definitions' @('item_id'))
	)
)

$newIds = @{}
$newLoadOrders = @{}
$newPaths = @{}
foreach ($definition in $newDefinitions) {
	$newIds.Add([string]$definition.id, $true)
	$newLoadOrders.Add([int]$definition.load_order, $true)
	$newPaths.Add([string]$definition.path, $true)
	Assert-ManifestDefinition $definition $definition
}

$existingIds = @{}
$existingLoadOrders = @{}
$existingPaths = @{}
$remainingDefinitions = New-Object 'System.Collections.Generic.List[object]'
foreach ($entry in @($manifestObject.files)) {
	$id = [string]$entry.id
	$loadOrder = [int]$entry.load_order
	$path = [string]$entry.path
	if ($existingIds.ContainsKey($id)) {
		throw "manifest 文件 ID 重复：$id"
	}
	$existingIds.Add($id, $true)
	if ($existingLoadOrders.ContainsKey($loadOrder)) {
		throw "manifest load_order 重复：$loadOrder"
	}
	$existingLoadOrders.Add($loadOrder, $true)
	if ($existingPaths.ContainsKey($path)) {
		throw "manifest path 重复：$path"
	}
	$existingPaths.Add($path, $true)

	if (-not $newIds.ContainsKey($id)) {
		if ($newLoadOrders.ContainsKey($loadOrder)) {
			throw "manifest load_order 冲突：$loadOrder"
		}
		if ($newPaths.ContainsKey($path)) {
			throw "manifest path 冲突：$path"
		}
		[void]$remainingDefinitions.Add($entry)
	}

}

foreach ($definition in $newDefinitions) {
	[void]$remainingDefinitions.Add($definition)
}
$finalDefinitions = @($remainingDefinitions.ToArray() |
	Sort-Object @{Expression = { [int]$_.load_order }}, @{Expression = { [string]$_.id }})

$finalIds = @{}
$finalLoadOrders = @{}
foreach ($entry in $finalDefinitions) {
	if ($finalIds.ContainsKey([string]$entry.id)) {
		throw "最终 manifest 文件 ID 重复：$($entry.id)"
	}
	if ($finalLoadOrders.ContainsKey([int]$entry.load_order)) {
		throw "最终 manifest load_order 重复：$($entry.load_order)"
	}
	$finalIds.Add([string]$entry.id, $true)
	$finalLoadOrders.Add([int]$entry.load_order, $true)
}

$manifestObject.data_version = 'inc2.2b.0'
$manifestObject.files = $finalDefinitions

$outputNames = @(
	'technique_definitions.csv',
	'technique_chapters.csv',
	'item_definitions.csv',
	'stage_book_pool_entries.csv',
	'minor_breakthrough_requirements.csv',
	'major_breakthrough_recipe_entries.csv'
)
$outputTexts = [ordered]@{}
$outputTexts['technique_definitions.csv'] = Convert-ToRfc4180Csv $techniqueHeaders $techniqueRows
$outputTexts['technique_chapters.csv'] = Convert-ToRfc4180Csv $chapterHeaders $chapterRows
$outputTexts['item_definitions.csv'] = Convert-ToRfc4180Csv $definitionHeaders $itemRows
$outputTexts['stage_book_pool_entries.csv'] = Convert-ToRfc4180Csv $stageHeaders $candidateStageRows
$outputTexts['minor_breakthrough_requirements.csv'] = Convert-ToRfc4180Csv $minorHeaders $candidateMinorRows
$outputTexts['major_breakthrough_recipe_entries.csv'] = Convert-ToRfc4180Csv $majorHeaders $candidateMajorRows

$formalTargets = @{}
foreach ($name in $outputNames) {
	$target = Join-Path $FormalDataDir $name
	if (Test-Path -LiteralPath $target -PathType Container) {
		throw "正式输出路径是目录：$target"
	}
	$formalTargets.Add($name, $target)
}
if (Test-Path -LiteralPath $ManifestPath -PathType Container) {
	throw "manifest 路径是目录：$ManifestPath"
}

$stageParent = Split-Path -Parent $FormalDataDir
$stageRoot = Join-Path $stageParent ('.batch2_import_' + [Guid]::NewGuid().ToString('N'))
if (Test-Path -LiteralPath $stageRoot) {
	throw "暂存目录意外已存在：$stageRoot"
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$stagedByName = @{}

try {
	New-Item -ItemType Directory -Path $stageRoot -Force | Out-Null

	foreach ($name in $outputNames) {
		$stagedPath = Join-Path $stageRoot $name
		[IO.File]::WriteAllText($stagedPath, $outputTexts[$name], $utf8NoBom)
		Assert-File $stagedPath "暂存输出 $name"
		$stagedByName.Add($name, $stagedPath)
	}

	foreach ($entry in $finalDefinitions) {
		$fileName = [IO.Path]::GetFileName(([string]$entry.path).Replace('/', '\'))
		$hashPath = $null
		if ($stagedByName.ContainsKey($fileName)) {
			$hashPath = $stagedByName[$fileName]
		} else {
			$hashPath = Resolve-ManifestFilePath $ManifestPath ([string]$entry.path)
		}
		Assert-File $hashPath "manifest 声明文件 $($entry.id)"
		$entry.sha256 = ((Get-FileHash -LiteralPath $hashPath -Algorithm SHA256).Hash).ToLowerInvariant()
	}

	$manifestStable = ConvertTo-StableValue $manifestObject
	$manifestText = ($manifestStable | ConvertTo-Json -Depth 100) + "`n"
	$stagedManifest = Join-Path $stageRoot 'data_manifest.json'
	[IO.File]::WriteAllText($stagedManifest, $manifestText, $utf8NoBom)
	Assert-File $stagedManifest '暂存 manifest'

	$stagedTargets = [ordered]@{}
	foreach ($name in $outputNames) {
		$stagedTargets[$formalTargets[$name]] = $stagedByName[$name]
	}
	$stagedTargets[$ManifestPath] = $stagedManifest

	$backups = @{}
	$installedTargets = New-Object 'System.Collections.Generic.List[string]'
	try {
		foreach ($target in $stagedTargets.Keys) {
			$backup = Join-Path $stageRoot ('backup_' + [Guid]::NewGuid().ToString('N'))
			if (Test-Path -LiteralPath $target -PathType Leaf) {
				Move-Item -LiteralPath $target -Destination $backup -Force
				$backups.Add($target, $backup)
			} elseif (Test-Path -LiteralPath $target) {
				throw "目标路径不是文件：$target"
			}

			Move-Item -LiteralPath $stagedTargets[$target] -Destination $target -Force
			[void]$installedTargets.Add($target)
		}
	} catch {
		$rollbackErrors = New-Object 'System.Collections.Generic.List[string]'
		for ($i = $installedTargets.Count - 1; $i -ge 0; $i--) {
			$target = $installedTargets[$i]
			try {
				if (Test-Path -LiteralPath $target -PathType Leaf) {
					Remove-Item -LiteralPath $target -Force
				}
			} catch {
				[void]$rollbackErrors.Add("删除新文件失败：$target")
			}

		}
		foreach ($target in $backups.Keys) {
			try {
				if (Test-Path -LiteralPath $target -PathType Leaf) {
					Remove-Item -LiteralPath $target -Force
				}
				Move-Item -LiteralPath $backups[$target] -Destination $target -Force
			} catch {
				[void]$rollbackErrors.Add("恢复原文件失败：$target")
			}
		}
		if ($rollbackErrors.Count -gt 0) {
			throw ("导入失败且回滚失败：" + [string]::Join('; ', $rollbackErrors.ToArray()))
		}
		throw
	}
} finally {
	if (Test-Path -LiteralPath $stageRoot -PathType Container) {
		Remove-Item -LiteralPath $stageRoot -Recurse -Force
	}
}

Write-Output 'Imported batch 2B formal data: inc2.2b.0'
