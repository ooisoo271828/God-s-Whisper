
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$stopwatch = [Diagnostics.Stopwatch]::StartNew()
$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $scriptRoot
$integratorPath = Join-Path $scriptRoot 'integrate_batch2_data.ps1'
$sourceFormal = Join-Path $repoRoot 'data/tables'
$sourceCandidate = Join-Path $repoRoot 'data/generated/batch2'
$sourceManifest = Join-Path $repoRoot 'data/data_manifest.json'
$powershellPath = (Get-Process -Id $PID).Path
$checkCount = 0

function Assert-Rule {
	param(
		[bool]$Condition,
		[string]$Label,
		[object[]]$Samples = @()
	)

	$script:checkCount++
	if (-not $Condition) {
		$sampleText = if ($Samples.Count -gt 0) {
			' sample=' + [string]::Join('; ', @($Samples | Select-Object -First 4))
		} else {
			''
		}
		throw "CHECK FAILED: $Label$sampleText"
	}
}

function Assert-Equal {
	param([object]$Actual, [object]$Expected, [string]$Label)
	Assert-Rule ($Actual -eq $Expected) "$Label actual=$Actual expected=$Expected"
}

function Invoke-Integration {
	param(
		[string]$FormalDir,
		[string]$CandidateDir,
		[string]$Manifest,
		[bool]$ExpectFailure = $false
	)

	$arguments = @(
		'-NoProfile',
		'-File', $integratorPath,
		'-FormalDataDir', $FormalDir,
		'-CandidateDir', $CandidateDir,
		'-ManifestPath', $Manifest
	)
	$previous = $ErrorActionPreference
	try {
		$ErrorActionPreference = 'Continue'
		$output = @(& $powershellPath @arguments 2>&1)
		$exitCode = $LASTEXITCODE
	} finally {

		$ErrorActionPreference = $previous
	}

	if ($ExpectFailure) {
		Assert-Rule ($exitCode -ne 0) '损坏候选必须被拒绝' $output
		return
	}
	Assert-Rule ($exitCode -eq 0) '正式导入成功' $output
}

function Get-Bytes {
	param([string]$Path)
	return [IO.File]::ReadAllBytes($Path)
}

function Get-TargetNames {
	return @(
		'technique_definitions.csv',
		'technique_chapters.csv',
		'item_definitions.csv',
		'stage_book_pool_entries.csv',
		'minor_breakthrough_requirements.csv',
		'major_breakthrough_recipe_entries.csv'
	)
}

function Get-TargetHashes {
	param([string]$FormalDir, [string]$Manifest)

	$result = @{}
	foreach ($name in @(Get-TargetNames)) {
		$result.Add($name, (Get-FileHash -LiteralPath (Join-Path $FormalDir $name) -Algorithm SHA256).Hash)
	}
	$result.Add('data_manifest.json', (Get-FileHash -LiteralPath $Manifest -Algorithm SHA256).Hash)
	return $result
}

$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/')
$tempPrefix = $tempRoot + [IO.Path]::DirectorySeparatorChar
$testRoot = Join-Path $tempRoot ('batch2_data_integration_' + [Guid]::NewGuid().ToString('N'))
$passed = $false

try {
	Assert-Rule $testRoot.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase) `
		'TEMP fixture path safety'
	New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

	$formalDir = Join-Path $testRoot 'formal'
	$candidateDir = Join-Path $testRoot 'candidate'
	$badCandidateDir = Join-Path $testRoot 'candidate_bad'
	New-Item -ItemType Directory -Path $formalDir -Force | Out-Null
	New-Item -ItemType Directory -Path $candidateDir -Force | Out-Null
	New-Item -ItemType Directory -Path $badCandidateDir -Force | Out-Null

	$formalNames = @(
		'paths.csv',
		'realms.csv',
		'technique_definitions.csv',
		'technique_chapters.csv',
		'item_definitions.csv'

	)
	foreach ($name in $formalNames) {
		Copy-Item -LiteralPath (Join-Path $sourceFormal $name) `
			-Destination (Join-Path $formalDir $name)
	}

	$candidateNames = @(
		'technique_definitions.csv',
		'technique_chapters.csv',
		'item_definitions.csv',
		'minor_breakthrough_material_definitions.csv',
		'major_breakthrough_material_definitions.csv',
		'stage_book_pool_entries.csv',
		'minor_breakthrough_requirements.csv',
		'major_breakthrough_recipe_entries.csv'
	)
	foreach ($name in $candidateNames) {
		$source = Join-Path $sourceCandidate $name
		Copy-Item -LiteralPath $source -Destination (Join-Path $candidateDir $name)
		Copy-Item -LiteralPath $source -Destination (Join-Path $badCandidateDir $name)
	}

	$manifestPath = Join-Path $testRoot 'data_manifest.json'
	$manifestObject = Get-Content -Raw -LiteralPath $sourceManifest -Encoding UTF8 |
		ConvertFrom-Json
	$keepManifestIds = @(
		'realms',
		'paths',
		'technique_definitions',
		'technique_chapters',
		'item_definitions'
	)
	$manifestObject.files = @($manifestObject.files |
		Where-Object { $keepManifestIds -contains [string]$_.id })
	[IO.File]::WriteAllText(
		$manifestPath,
		(($manifestObject | ConvertTo-Json -Depth 100) + "`n"),
		(New-Object System.Text.UTF8Encoding($false))
	)

	Invoke-Integration $formalDir $candidateDir $manifestPath

	$targetNames = @(Get-TargetNames)
	$missing = @($targetNames | Where-Object {
		-not (Test-Path -LiteralPath (Join-Path $formalDir $_) -PathType Leaf)
	})
	Assert-Rule ($missing.Count -eq 0) '六张正式目标表已生成' $missing

	$expectedHeaders = @{
		'technique_definitions.csv' = 'technique_id,display_name,realm_id,compatible_path_ids,chapter_count,sort_order'
		'technique_chapters.csv' = 'chapter_id,technique_id,volume_index,chapter_index,display_name,sort_order'
		'item_definitions.csv' = 'item_id,display_name,item_category,is_stackable,max_stack,container_capacity,content_chapter_ids,description'
		'stage_book_pool_entries.csv' = 'pool_id,path_id,target_realm_id,pool_index,book_item_id,technique_id,origin,sort_order'
		'minor_breakthrough_requirements.csv' = 'path_id,realm_id,material_item_id,quantity,sort_order'
		'major_breakthrough_recipe_entries.csv' = 'recipe_id,path_id,target_realm_id,recipe_index,material_item_id,quantity,sort_order'
	}
	$headerFailures = New-Object 'System.Collections.Generic.List[string]'
	$bomFailures = New-Object 'System.Collections.Generic.List[string]'
	foreach ($name in $targetNames) {
		$path = Join-Path $formalDir $name

		$header = [string](Get-Content -LiteralPath $path -Encoding UTF8 -TotalCount 1)
		if ($header -cne $expectedHeaders[$name]) {
			[void]$headerFailures.Add($name)
		}
		$bytes = Get-Bytes $path
		if ($bytes.Count -ge 3 -and $bytes[0] -eq 239 -and
			$bytes[1] -eq 187 -and $bytes[2] -eq 191) {
			[void]$bomFailures.Add($name)
		}
	}
	Assert-Rule ($headerFailures.Count -eq 0) '目标表头聚合检查' $headerFailures
	Assert-Rule ($bomFailures.Count -eq 0) 'CSV UTF-8 无 BOM' $bomFailures

	$counts = @{}
	foreach ($name in $targetNames) {
		$counts.Add($name, @(Import-Csv -LiteralPath (Join-Path $formalDir $name) -Encoding UTF8).Count)
	}
	Assert-Rule (
		$counts['technique_definitions.csv'] -eq 130 -and
		$counts['technique_chapters.csv'] -eq 137 -and
		$counts['item_definitions.csv'] -eq 182 -and
		$counts['stage_book_pool_entries.csv'] -eq 120 -and
		$counts['minor_breakthrough_requirements.csv'] -eq 12 -and
		$counts['major_breakthrough_recipe_entries.csv'] -eq 42
	) '正式合并计数 130/137/182 与 120/12/42'

	$techniques = @(Import-Csv (Join-Path $formalDir 'technique_definitions.csv'))
	$chapters = @(Import-Csv (Join-Path $formalDir 'technique_chapters.csv'))
	$items = @(Import-Csv (Join-Path $formalDir 'item_definitions.csv'))
	$stage = @(Import-Csv (Join-Path $formalDir 'stage_book_pool_entries.csv'))
	$minor = @(Import-Csv (Join-Path $formalDir 'minor_breakthrough_requirements.csv'))
	$major = @(Import-Csv (Join-Path $formalDir 'major_breakthrough_recipe_entries.csv'))
	$techniqueIds = @{}
	$chapterIds = @{}
	$itemIds = @{}
	$referenceFailures = New-Object 'System.Collections.Generic.List[string]'
	foreach ($row in $techniques) {
		$techniqueIds[[string]$row.technique_id] = $true
	}
	foreach ($row in $chapters) {
		$chapterIds[[string]$row.chapter_id] = $true
		if (-not $techniqueIds.ContainsKey([string]$row.technique_id)) {
			[void]$referenceFailures.Add("chapter.technique=$($row.technique_id)")
		}
	}
	foreach ($row in $items) {
		$itemIds[[string]$row.item_id] = $true
		if (-not [string]::IsNullOrWhiteSpace([string]$row.content_chapter_ids)) {
			foreach ($id in ([string]$row.content_chapter_ids).Split('|')) {
				if (-not $chapterIds.ContainsKey($id)) {
					[void]$referenceFailures.Add("item.chapter=$id")
				}
			}
		}
	}
	foreach ($row in $stage) {
		if (-not $itemIds.ContainsKey([string]$row.book_item_id) -or
			-not $techniqueIds.ContainsKey([string]$row.technique_id)) {
			[void]$referenceFailures.Add("stage=$($row.pool_id)")
		}

	}
	foreach ($row in $minor) {
		if (-not $itemIds.ContainsKey([string]$row.material_item_id)) {
			[void]$referenceFailures.Add("minor=$($row.material_item_id)")
		}
	}
	foreach ($row in $major) {
		if (-not $itemIds.ContainsKey([string]$row.material_item_id)) {
			[void]$referenceFailures.Add("major=$($row.material_item_id)")
		}
	}
	Assert-Rule ($referenceFailures.Count -eq 0) 'chapter/item/stage/material 引用闭合' $referenceFailures

	$poolGroups = @{}
	foreach ($row in $stage) {
		$key = "$($row.pool_id)|$($row.path_id)|$($row.target_realm_id)"
		if (-not $poolGroups.ContainsKey($key)) {
			$poolGroups.Add($key, (New-Object 'System.Collections.Generic.List[object]'))
		}
		[void]$poolGroups[$key].Add($row)
	}
	$poolFailures = @($poolGroups.Keys | Where-Object {
		$entries = @($poolGroups[$_].ToArray())
		$indices = @($entries | ForEach-Object { [int]$_.pool_index } | Sort-Object)
		$pathCount = @($entries | Where-Object { $_.origin -ceq 'path' }).Count
		$sharedCount = @($entries | Where-Object { $_.origin -ceq 'shared' }).Count
		$entries.Count -ne 10 -or
		[string]::Join(',', $indices) -cne '1,2,3,4,5,6,7,8,9,10' -or
		$pathCount -ne 6 -or $sharedCount -ne 4
	})
	Assert-Rule ($poolGroups.Count -eq 12 -and $poolFailures.Count -eq 0) `
		'12 个 stage pool 均为 10 行、6 path+4 shared、序号连续' $poolFailures

	$recipeGroups = @{}
	foreach ($row in $major) {
		if (-not $recipeGroups.ContainsKey([string]$row.recipe_id)) {
			$recipeGroups.Add([string]$row.recipe_id, (New-Object 'System.Collections.Generic.List[int]'))
		}
		[void]$recipeGroups[[string]$row.recipe_id].Add([int]$row.recipe_index)
	}
	$recipeFailures = @($recipeGroups.Keys | Where-Object {
		$indices = @($recipeGroups[$_].ToArray() | Sort-Object)
		$indices.Count -lt 3 -or $indices.Count -gt 4 -or
		[string]::Join(',', $indices) -notmatch '^(1,2,3|1,2,3,4)$'
	})
	Assert-Rule ($recipeGroups.Count -eq 12 -and $recipeFailures.Count -eq 0) `
		'12 个大突破配方且每方 3/4 项、序号连续' $recipeFailures

	$manifest = Get-Content -Raw -LiteralPath $manifestPath -Encoding UTF8 |
		ConvertFrom-Json
	$manifestFiles = @($manifest.files)
	$manifestIds = @($manifestFiles | ForEach-Object { [string]$_.id })
	$manifestShapeFailures = New-Object 'System.Collections.Generic.List[string]'
	foreach ($entry in $manifestFiles | Where-Object { $_.format -ceq 'csv' }) {
		if (-not ($entry.primary_key -is [array]) -or @($entry.primary_key).Count -eq 0) {
			[void]$manifestShapeFailures.Add("$($entry.id).primary_key")
		}
		if (-not ($entry.references -is [array])) {
			[void]$manifestShapeFailures.Add("$($entry.id).references")
		}
		foreach ($reference in @($entry.references)) {
			if (-not ($reference.source_columns -is [array]) -or -not ($reference.target_columns -is [array])) {
				[void]$manifestShapeFailures.Add("$($entry.id).reference_columns")
			}
		}
	}
	Assert-Rule ($manifestShapeFailures.Count -eq 0) 'manifest 数组结构保持' $manifestShapeFailures
	$newManifestFailures = New-Object 'System.Collections.Generic.List[string]'
	if ($manifest.data_version -cne 'inc2.2b.0') {
		[void]$newManifestFailures.Add('data_version')
	}
	foreach ($requiredId in @(
		'stage_book_pool_entries',
		'minor_breakthrough_requirements',
		'major_breakthrough_recipe_entries'
	)) {
		if ($manifestIds -notcontains $requiredId) {
			[void]$newManifestFailures.Add($requiredId)
		}
	}
	Assert-Rule ($newManifestFailures.Count -eq 0) 'manifest 版本和三条定义存在'

	$schemaFailures = @()
	foreach ($id in @('stage_book_pool_entries', 'minor_breakthrough_requirements', 'major_breakthrough_recipe_entries')) {
		$entry = $manifestFiles | Where-Object { $_.id -ceq $id }
		$schemaFailures += @($entry.schema_version -ne 1)
		$schemaFailures += @($entry.load_order -notin @(55, 56, 57))
		$schemaFailures += @($entry.columns.Count -lt 5)
		$schemaFailures += @($entry.references.Count -lt 3)
	}
	Assert-Rule (-not ($schemaFailures -contains $true)) 'manifest 三条 schema/外键聚合检查'

	$hashFailures = New-Object 'System.Collections.Generic.List[string]'
	foreach ($entry in $manifestFiles) {
		$fileName = [IO.Path]::GetFileName(([string]$entry.path).Replace('/', '\'))
		$physical = if ($targetNames -contains $fileName) {
			Join-Path $formalDir $fileName
		} else {
			$null
		}
		if ($null -ne $physical -and (Test-Path -LiteralPath $physical -PathType Leaf)) {
			$actual = (Get-FileHash -LiteralPath $physical -Algorithm SHA256).Hash.ToLowerInvariant()
			if ($actual -cne [string]$entry.sha256) {
				[void]$hashFailures.Add($entry.id)
			}
		}
	}
	Assert-Rule ($hashFailures.Count -eq 0) 'manifest 目标表 SHA-256'

	$hashesOne = Get-TargetHashes $formalDir $manifestPath
	Invoke-Integration $formalDir $candidateDir $manifestPath
	$hashesTwo = Get-TargetHashes $formalDir $manifestPath
	$determinismFailures = @($hashesOne.Keys | Where-Object {
		$hashesOne[$_] -cne $hashesTwo[$_]
	})
	Assert-Rule ($determinismFailures.Count -eq 0) '两次导入逐文件 SHA-256 一致' $determinismFailures

	$badStagePath = Join-Path $badCandidateDir 'stage_book_pool_entries.csv'
	$badStageRows = @(Import-Csv -LiteralPath $badStagePath)
	$badId = [string]$badStageRows[0].book_item_id
	$badText = [IO.File]::ReadAllText($badStagePath, (New-Object System.Text.UTF8Encoding($false)))
	$badText = $badText.Replace($badId, 'item_missing_batch2')
	Assert-Rule ($badText -notmatch [Regex]::Escape($badId)) '损坏候选 fixture 已改变'
	[IO.File]::WriteAllText($badStagePath, $badText, (New-Object System.Text.UTF8Encoding($false)))

	$beforeBad = @{}
	foreach ($name in $targetNames) {
		$beforeBad.Add($name, (Get-Bytes (Join-Path $formalDir $name)))
	}
	$beforeBad.Add('data_manifest.json', (Get-Bytes $manifestPath))
	Invoke-Integration $formalDir $badCandidateDir $manifestPath $true
	$changedAfterBad = New-Object 'System.Collections.Generic.List[string]'
	foreach ($name in $beforeBad.Keys) {
		$path = if ($name -ceq 'data_manifest.json') {
			$manifestPath
		} else {
			Join-Path $formalDir $name
		}
		$after = Get-Bytes $path
		$beforeSignature = [Convert]::ToBase64String([byte[]]$beforeBad[$name])
		$afterSignature = [Convert]::ToBase64String([byte[]]$after)
		if ($beforeSignature -cne $afterSignature) {
			[void]$changedAfterBad.Add($name)
		}

	}
	Assert-Rule ($changedAfterBad.Count -eq 0) `
		'损坏候选失败后 TEMP 正式副本字节不变' $changedAfterBad

	$stagingLeftovers = @(
		Get-ChildItem -LiteralPath (Split-Path -Parent $formalDir) -Force -Directory |
		Where-Object { $_.Name -like '.batch2_import_*' }
	)
	$stagingNames = @($stagingLeftovers | ForEach-Object { $_.Name })
	Assert-Rule ($stagingLeftovers.Count -eq 0) '导入暂存目录安全清理' $stagingNames

	$passed = $true
} finally {
	$stopwatch.Stop()
	if (Test-Path -LiteralPath $testRoot -PathType Container) {
		$resolved = [IO.Path]::GetFullPath((Resolve-Path -LiteralPath $testRoot).Path).TrimEnd('\', '/')
		$cleanupSafe = $resolved -ceq $testRoot.TrimEnd('\', '/') -and
			$resolved.StartsWith(
				$tempPrefix.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar,
				[StringComparison]::OrdinalIgnoreCase
			)
		if (-not $cleanupSafe) {
			throw "拒绝清理不安全 TEMP 路径：$resolved"
		}
		Remove-Item -LiteralPath $testRoot -Recurse -Force
	}
}

if ($passed) {
	Write-Output "PASS checks=$checkCount elapsed_ms=$($stopwatch.ElapsedMilliseconds)"
}
