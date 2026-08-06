[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$stopwatch = [Diagnostics.Stopwatch]::StartNew()
$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $scriptRoot
$generatorPath = Join-Path $scriptRoot 'generate_batch2_materials.ps1'
$minorPath = Join-Path $repoRoot 'data/design/minor_breakthrough_materials.csv'
$majorPath = Join-Path $repoRoot 'data/design/major_breakthrough_materials.csv'
$recipePath = Join-Path $repoRoot 'data/design/major_breakthrough_recipes.csv'
$pathsPath = Join-Path $repoRoot 'data/tables/paths.csv'
$realmsPath = Join-Path $repoRoot 'data/tables/realms.csv'
$outputNames = @(
	'minor_breakthrough_material_definitions.csv',
	'major_breakthrough_material_definitions.csv',
	'minor_breakthrough_requirements.csv',
	'major_breakthrough_recipe_entries.csv',
	'material_id_map.csv'
)
$checkCount = 0

function Assert-Rule {
	param(
		[bool]$Condition,
		[string]$Rule,
		[object[]]$Failures
	)
	$script:checkCount++
	if ($Condition) {
		return
	}
	$samples = @($Failures | Select-Object -First 5 | ForEach-Object { [string]$_ })
	if ($samples.Count -gt 0) {
		throw "CHECK FAILED: $Rule; samples=$($samples -join '; ')"
	}
	throw "CHECK FAILED: $Rule"
}

function Assert-NoFailures {
	param(
		[System.Collections.Generic.List[string]]$Failures,
		[string]$Rule
	)
	Assert-Rule ($Failures.Count -eq 0) $Rule $Failures
}

function Assert-Equal {
	param([object]$Actual, [object]$Expected, [string]$Rule)
	Assert-Rule ([string]$Actual -ceq [string]$Expected) $Rule @(
		"actual=$Actual expected=$Expected"
	)
}

function Add-Failure {
	param(
		[System.Collections.Generic.List[string]]$Failures,
		[string]$Message
	)
	[void]$Failures.Add($Message)
}

function Add-IdFailures {
	param(
		[object[]]$Rows,
		[string]$Column,
		[string]$Label,
		[System.Collections.Generic.List[string]]$Illegal,
		[System.Collections.Generic.List[string]]$Duplicate
	)
	$seen = @{}
	foreach ($row in $Rows) {
		$id = [string]$row.$Column
		if ($id.Length -gt 96 -or
			$id -notmatch '^[a-z][a-z0-9_]*$' -or
			$id.StartsWith('_') -or
			$id.EndsWith('_') -or
			$id.Contains('__')) {
			Add-Failure $Illegal "$Label=$id"
		}
		if ($seen.ContainsKey($id)) {
			Add-Failure $Duplicate "$Label=$id"
		} else {
			$seen.Add($id, $true)
		}
	}
}

function Invoke-Generator {
	param([string]$OutputDirectory, [string]$InputRecipePath)
	$powershellPath = (Get-Command pwsh.exe -ErrorAction Stop).Source
	$args = @(
		'-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
		'-File', $generatorPath,
		'-MinorMaterialsPath', $minorPath,
		'-MajorMaterialsPath', $majorPath,
		'-MajorRecipesPath', $InputRecipePath,
		'-PathsPath', $pathsPath,
		'-RealmsPath', $realmsPath,
		'-OutputDir', $OutputDirectory
	)
	$previous = $ErrorActionPreference
	try {
		$ErrorActionPreference = 'Continue'
		$output = @(& $powershellPath @args 2>&1)
		$exitCode = $LASTEXITCODE
	} finally {
		$ErrorActionPreference = $previous
	}
	Assert-Rule ($exitCode -eq 0) 'generator should succeed' $output
}

function Invoke-GeneratorExpectFailure {
	param([string]$OutputDirectory, [string]$InputRecipePath)
	$powershellPath = (Get-Command pwsh.exe -ErrorAction Stop).Source
	$args = @(
		'-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
		'-File', $generatorPath,
		'-MinorMaterialsPath', $minorPath,
		'-MajorMaterialsPath', $majorPath,
		'-MajorRecipesPath', $InputRecipePath,
		'-PathsPath', $pathsPath,
		'-RealmsPath', $realmsPath,
		'-OutputDir', $OutputDirectory
	)
	$previous = $ErrorActionPreference
	try {
		$ErrorActionPreference = 'Continue'
		$output = @(& $powershellPath @args 2>&1)
		$exitCode = $LASTEXITCODE
	} finally {
		$ErrorActionPreference = $previous
	}
	Assert-Rule ($exitCode -ne 0) 'corrupted recipe input should be rejected' $output
}

function Assert-OutputFiles {
	param([string]$Directory)
	$missing = New-Object 'System.Collections.Generic.List[string]'
	foreach ($name in $outputNames) {
		if (-not (Test-Path -LiteralPath (Join-Path $Directory $name) -PathType Leaf)) {
			Add-Failure $missing $name
		}
	}
	Assert-NoFailures $missing 'required material output files'
	$staging = @(Get-ChildItem -LiteralPath $Directory -Force -Directory |
		Where-Object { $_.Name -like '.batch2_materials_stage_*' })
	$stagingNames = @($staging | ForEach-Object { $_.Name })
	Assert-Rule ($staging.Count -eq 0) 'generator staging directory cleanup' $stagingNames
}

function Read-OutputRows {
	param([string]$Directory, [string]$Name)
	return @(Import-Csv -LiteralPath (Join-Path $Directory $Name) -Encoding UTF8)
}

$expectedHeaders = @{
	'minor_breakthrough_material_definitions.csv' = @(
		'item_id', 'display_name', 'item_category', 'is_stackable', 'max_stack',
		'container_capacity', 'content_chapter_ids', 'description'
	)
	'major_breakthrough_material_definitions.csv' = @(
		'item_id', 'display_name', 'item_category', 'is_stackable', 'max_stack',
		'container_capacity', 'content_chapter_ids', 'description'
	)
	'minor_breakthrough_requirements.csv' = @(
		'path_id', 'realm_id', 'material_item_id', 'quantity', 'sort_order'
	)
	'major_breakthrough_recipe_entries.csv' = @(
		'recipe_id', 'path_id', 'target_realm_id', 'recipe_index',
		'material_item_id', 'quantity', 'sort_order'
	)
	'material_id_map.csv' = @(
		'source_kind', 'source_key', 'source_name', 'item_id', 'sort_order'
	)
}

$minorSources = @(Import-Csv -LiteralPath $minorPath -Encoding UTF8)
$majorSources = @(Import-Csv -LiteralPath $majorPath -Encoding UTF8)
$pathSources = @(Import-Csv -LiteralPath $pathsPath -Encoding UTF8)
$realmSources = @(Import-Csv -LiteralPath $realmsPath -Encoding UTF8)
$pathById = @{}
$realmById = @{}
foreach ($row in $pathSources) {
	$pathById.Add([string]$row.path_id, $row)
}
foreach ($row in $realmSources) {
	$realmById.Add([string]$row.realm_id, $row)
}
$minorByKey = @{}
foreach ($row in $minorSources) {
	$minorByKey.Add([string]$row.material_key, $row)
}
$majorByCode = @{}
foreach ($row in $majorSources) {
	$majorByCode.Add([string]$row.material_code, $row)
}

function Assert-OutputSet {
	param([string]$Directory)

	Assert-OutputFiles $Directory
	$headerFailures = New-Object 'System.Collections.Generic.List[string]'
	$bomFailures = New-Object 'System.Collections.Generic.List[string]'
	foreach ($name in $outputNames) {
		$path = Join-Path $Directory $name
		$actualHeader = [string](Get-Content -LiteralPath $path -Encoding UTF8 -TotalCount 1)
		$expectedHeader = [string]::Join(',', $expectedHeaders[$name])
		if ($actualHeader -cne $expectedHeader) {
			Add-Failure $headerFailures "$name actual=$actualHeader"
		}
		$bytes = [IO.File]::ReadAllBytes($path)
		if ($bytes.Count -ge 3 -and
			$bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) {
			Add-Failure $bomFailures $name
		}
	}
	Assert-NoFailures $headerFailures 'output headers'
	Assert-NoFailures $bomFailures 'UTF-8 without BOM'

	$minorItems = @(Read-OutputRows $Directory 'minor_breakthrough_material_definitions.csv')
	$majorItems = @(Read-OutputRows $Directory 'major_breakthrough_material_definitions.csv')
	$minorRequirements = @(Read-OutputRows $Directory 'minor_breakthrough_requirements.csv')
	$recipeEntries = @(Read-OutputRows $Directory 'major_breakthrough_recipe_entries.csv')
	$maps = @(Read-OutputRows $Directory 'material_id_map.csv')
	$countFailures = New-Object 'System.Collections.Generic.List[string]'
	$counts = @{
		minor = $minorItems.Count
		major = $majorItems.Count
		requirements = $minorRequirements.Count
		recipes = $recipeEntries.Count
		maps = $maps.Count
	}
	$expectedCounts = @{
		minor = 12
		major = 32
		requirements = 12
		recipes = 42
		maps = 44
	}
	foreach ($key in $expectedCounts.Keys) {
		if ($counts[$key] -ne $expectedCounts[$key]) {
			Add-Failure $countFailures "$key actual=$($counts[$key]) expected=$($expectedCounts[$key])"
		}
	}
	Assert-NoFailures $countFailures 'five-file row counts'

	$illegalIds = New-Object 'System.Collections.Generic.List[string]'
	$duplicateIds = New-Object 'System.Collections.Generic.List[string]'
	Add-IdFailures $minorItems 'item_id' 'minor_item' $illegalIds $duplicateIds
	Add-IdFailures $majorItems 'item_id' 'major_item' $illegalIds $duplicateIds
	$distinctRecipeIds = @($recipeEntries | Select-Object -ExpandProperty recipe_id -Unique |
		ForEach-Object { [pscustomobject]@{ recipe_id = [string]$_ } })
	Add-IdFailures $distinctRecipeIds 'recipe_id' 'recipe' $illegalIds $duplicateIds
	Assert-NoFailures $illegalIds 'generated ID legality'
	Assert-NoFailures $duplicateIds 'generated ID uniqueness'

	$itemIds = @{}
	foreach ($row in @($minorItems + $majorItems)) {
		if ($itemIds.ContainsKey([string]$row.item_id)) {
			throw "CHECK FAILED: global item ID uniqueness; item=$($row.item_id)"
		}
		$itemIds.Add([string]$row.item_id, $row)
	}
	Assert-Equal $itemIds.Count 44 'global item ID count'

	$minorSemanticFailures = New-Object 'System.Collections.Generic.List[string]'
	foreach ($source in $minorSources) {
		$id = "item_breakthrough_b2_$(([string]$source.material_key).Substring(6))"
		if (-not $itemIds.ContainsKey($id)) {
			Add-Failure $minorSemanticFailures "missing=$id"
			continue
		}
		$row = $itemIds[$id]
		foreach ($pair in @(
			@('display_name', [string]$source.material_name),
			@('item_category', 'breakthrough_material'),
			@('is_stackable', 'true'),
			@('max_stack', '99'),
			@('container_capacity', '0'),
			@('content_chapter_ids', ''),
			@('description', [string]$source.material_name)
		)) {
			if ([string]$row.($pair[0]) -cne [string]$pair[1]) {
				Add-Failure $minorSemanticFailures "$id $($pair[0])"
			}
		}
	}
	Assert-NoFailures $minorSemanticFailures 'minor material semantics'

	$majorSemanticFailures = New-Object 'System.Collections.Generic.List[string]'
	foreach ($source in $majorSources) {
		$id = "item_realm_material_b2_m$([string]$source.material_code)"
		if (-not $itemIds.ContainsKey($id)) {
			Add-Failure $majorSemanticFailures "missing=$id"
			continue
		}
		$row = $itemIds[$id]
		foreach ($pair in @(
			@('display_name', [string]$source.material_name),
			@('item_category', 'realm_breakthrough_material'),
			@('is_stackable', 'true'),
			@('max_stack', '99'),
			@('container_capacity', '0'),
			@('content_chapter_ids', ''),
			@('description', [string]$source.material_name)
		)) {
			if ([string]$row.($pair[0]) -cne [string]$pair[1]) {
				Add-Failure $majorSemanticFailures "$id $($pair[0])"
			}
		}
	}
	Assert-NoFailures $majorSemanticFailures 'major material semantics'

	$requirementFailures = New-Object 'System.Collections.Generic.List[string]'
	$requirementKeys = @{}
	foreach ($row in $minorRequirements) {
		$key = "$($row.path_id)|$($row.realm_id)"
		if ($requirementKeys.ContainsKey($key)) {
			Add-Failure $requirementFailures "duplicate=$key"
		} else {
			$requirementKeys.Add($key, $row)
		}
		if (-not $pathById.ContainsKey([string]$row.path_id) -or
			-not $realmById.ContainsKey([string]$row.realm_id)) {
			Add-Failure $requirementFailures "unknown reference=$key"
		}
		if (-not $itemIds.ContainsKey([string]$row.material_item_id)) {
			Add-Failure $requirementFailures "unknown item=$($row.material_item_id)"
		}
		if ([string]$row.quantity -cne '1') {
			Add-Failure $requirementFailures "quantity=$($row.quantity)"
		}
	}
	foreach ($source in $minorSources) {
		$key = "$($source.path_id)|$($source.realm_id)"
		$id = "item_breakthrough_b2_$(([string]$source.material_key).Substring(6))"
		if (-not $requirementKeys.ContainsKey($key) -or
			[string]$requirementKeys[$key].material_item_id -cne $id) {
			Add-Failure $requirementFailures "coverage=$key"
		}
	}
	Assert-NoFailures $requirementFailures 'minor requirement closure and coverage'

	$recipeFailures = New-Object 'System.Collections.Generic.List[string]'
	$recipeGroups = @{}
	$entryKeys = @{}
	foreach ($row in $recipeEntries) {
		$rank = 0
		if (-not [int]::TryParse([string]$row.recipe_index, [ref]$rank) -or $rank -lt 1) {
			Add-Failure $recipeFailures "bad recipe_index=$($row.recipe_index)"
			continue
		}
		if (-not $pathById.ContainsKey([string]$row.path_id) -or
			-not $realmById.ContainsKey([string]$row.target_realm_id)) {
			Add-Failure $recipeFailures "unknown path/realm=$($row.recipe_id)"
			continue
		}
		$path = $pathById[[string]$row.path_id]
		$realm = $realmById[[string]$row.target_realm_id]
		$targetRank = [int]$realm.rank
		if ($targetRank -gt [int]$realmById[$path.max_realm_id].rank) {
			Add-Failure $recipeFailures "path limit=$($row.recipe_id)"
		}
		$expectedId = "recipe_b2_$(([string]$row.path_id).Substring(5))_r$targetRank"
		if ([string]$row.recipe_id -cne $expectedId) {
			Add-Failure $recipeFailures "recipe id=$($row.recipe_id)"
		}
		if (-not $itemIds.ContainsKey([string]$row.material_item_id)) {
			Add-Failure $recipeFailures "item reference=$($row.material_item_id)"
		}
		if ([string]$row.quantity -cne '1') {
			Add-Failure $recipeFailures "quantity=$($row.recipe_id)"
		}
		$entryKey = "$($row.recipe_id)|$rank"
		if ($entryKeys.ContainsKey($entryKey)) {
			Add-Failure $recipeFailures "duplicate entry=$entryKey"
		} else {
			$entryKeys.Add($entryKey, $true)
		}
		if (-not $recipeGroups.ContainsKey([string]$row.recipe_id)) {
			$recipeGroups.Add([string]$row.recipe_id, (New-Object 'System.Collections.Generic.List[int]'))
		}
		[void]$recipeGroups[[string]$row.recipe_id].Add($rank)
	}
	Assert-NoFailures $recipeFailures 'recipe references and semantics'

	$groupFailures = New-Object 'System.Collections.Generic.List[string]'
	$indexFailures = New-Object 'System.Collections.Generic.List[string]'
	if ($recipeGroups.Count -ne 12) {
		Add-Failure $groupFailures "groups=$($recipeGroups.Count)"
	}
	foreach ($recipeId in $recipeGroups.Keys) {
		$indices = @($recipeGroups[$recipeId].ToArray() | Sort-Object)
		if ($indices.Count -lt 3 -or $indices.Count -gt 4) {
			Add-Failure $groupFailures "$recipeId count=$($indices.Count)"
		}
		$expected = if ($indices.Count -eq 3) { '1,2,3' } elseif ($indices.Count -eq 4) { '1,2,3,4' } else { '' }
		if ($expected -ne '' -and ([string]::Join(',', $indices) -cne $expected)) {
			Add-Failure $indexFailures "$recipeId indices=$([string]::Join(',', $indices))"
		}
	}
	Assert-NoFailures $groupFailures 'recipe group count and sizes'
	Assert-NoFailures $indexFailures 'recipe index continuity'

	$mapFailures = New-Object 'System.Collections.Generic.List[string]'
	$mapKeys = @{}
	foreach ($row in $maps) {
		$sourceKind = [string]$row.source_kind
		$sourceKey = [string]$row.source_key
		$key = "$sourceKind|$sourceKey"
		if ($mapKeys.ContainsKey($key)) {
			Add-Failure $mapFailures "duplicate=$key"
		} else {
			$mapKeys.Add($key, $true)
		}
		$expected = $null
		if ($sourceKind -ceq 'minor' -and $minorByKey.ContainsKey($sourceKey)) {
			$expected = $minorByKey[$sourceKey]
		} elseif ($sourceKind -ceq 'major' -and $majorByCode.ContainsKey($sourceKey)) {
			$expected = $majorByCode[$sourceKey]
		} else {
			Add-Failure $mapFailures "unknown source=$key"
			continue
		}
		$expectedId = if ($sourceKind -ceq 'minor') {
			"item_breakthrough_b2_$($sourceKey.Substring(6))"
		} else {
			"item_realm_material_b2_m$sourceKey"
		}
		if ([string]$row.item_id -cne $expectedId -or
			[string]$row.source_name -cne [string]$expected.material_name) {
			Add-Failure $mapFailures "mapping=$key"
		}
	}
	Assert-NoFailures $mapFailures 'material map closure'
	Assert-Equal $mapKeys.Count 44 'material map count and uniqueness'
}

$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/')
$tempPrefix = $tempRoot + [IO.Path]::DirectorySeparatorChar
$testRoot = Join-Path $tempRoot ('batch2_materials_generator_' + [Guid]::NewGuid().ToString('N'))
$passed = $false
try {
	Assert-Rule $testRoot.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase) `
		'test directory below TEMP' @()
	New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
	$outputOne = Join-Path $testRoot 'output_one'
	$outputTwo = Join-Path $testRoot 'output_two'
	New-Item -ItemType Directory -Path $outputOne -Force | Out-Null
	$sentinelPath = Join-Path $outputOne 'technique_definitions.csv'
	[IO.File]::WriteAllText($sentinelPath, 'preserve-book-output', (New-Object System.Text.UTF8Encoding($false)))

	Invoke-Generator $outputOne $recipePath
	Assert-OutputSet $outputOne
	Assert-Equal (Get-Content -Raw -LiteralPath $sentinelPath) 'preserve-book-output' `
		'book output must not be overwritten'

	Invoke-Generator $outputTwo $recipePath

	$hashFailures = New-Object 'System.Collections.Generic.List[string]'
	foreach ($name in $outputNames) {
		$hashOne = (Get-FileHash -LiteralPath (Join-Path $outputOne $name) -Algorithm SHA256).Hash
		$hashTwo = (Get-FileHash -LiteralPath (Join-Path $outputTwo $name) -Algorithm SHA256).Hash
		if ($hashOne -cne $hashTwo) {
			Add-Failure $hashFailures $name
		}
	}
	Assert-NoFailures $hashFailures 'deterministic per-file SHA-256 hashes'

	$corruptRecipe = Join-Path $testRoot 'major_breakthrough_recipes_corrupt.csv'
	Copy-Item -LiteralPath $recipePath -Destination $corruptRecipe
	$recipeText = [IO.File]::ReadAllText($corruptRecipe, (New-Object System.Text.UTF8Encoding($false)))
	$corruptText = $recipeText -replace '(?m),001\r?$', ',999'
	Assert-Rule ($corruptText -cne $recipeText) 'corrupt recipe copy changed' @()
	[IO.File]::WriteAllText($corruptRecipe, $corruptText, (New-Object System.Text.UTF8Encoding($false)))
	$rejectedOutput = Join-Path $testRoot 'rejected_output'
	Invoke-GeneratorExpectFailure $rejectedOutput $corruptRecipe
	$partialOutputs = @($outputNames | Where-Object {
		Test-Path -LiteralPath (Join-Path $rejectedOutput $_) -PathType Leaf
	})
	Assert-Rule ($partialOutputs.Count -eq 0) 'rejected generation leaves no formal outputs' $partialOutputs

	$passed = $true
} finally {
	$stopwatch.Stop()
	if (Test-Path -LiteralPath $testRoot -PathType Container) {
		$resolved = [IO.Path]::GetFullPath((Resolve-Path -LiteralPath $testRoot).Path).TrimEnd('\', '/')
		$cleanupIsSafe = ($resolved -ceq $testRoot.TrimEnd('\', '/')) -and $resolved.StartsWith(
			$tempPrefix.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar,
			[StringComparison]::OrdinalIgnoreCase
		)
		Assert-Rule $cleanupIsSafe 'cleanup path exact and below TEMP' @()
		Remove-Item -LiteralPath $testRoot -Recurse -Force
	}
}

if ($passed) {
	Write-Output "PASS checks=$checkCount elapsed_ms=$($stopwatch.ElapsedMilliseconds)"
}
