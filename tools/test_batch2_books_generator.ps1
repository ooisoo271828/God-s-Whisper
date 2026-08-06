[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $scriptRoot
$generatorPath = Join-Path $scriptRoot 'generate_batch2_books.ps1'
$designPath = Join-Path $repoRoot 'data/design/technique_books_design.csv'
$stagePath = Join-Path $repoRoot 'data/design/stage_book_pools.csv'
$pathsPath = Join-Path $repoRoot 'data/tables/paths.csv'
$realmsPath = Join-Path $repoRoot 'data/tables/realms.csv'
$outputNames = @(
	'technique_definitions.csv',
	'technique_chapters.csv',
	'item_definitions.csv',
	'stage_book_pool_entries.csv',
	'book_id_map.csv'
)

$powershellPath = Join-Path $PSHOME 'powershell.exe'
if (-not (Test-Path -LiteralPath $powershellPath -PathType Leaf)) {
	$powershellPath = (Get-Command pwsh.exe -ErrorAction Stop).Source
}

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

function Add-Failure {
	param(
		[System.Collections.Generic.List[string]]$Failures,
		[string]$Message
	)

	[void]$Failures.Add($Message)
}

function Assert-NoFailures {
	param(
		[System.Collections.Generic.List[string]]$Failures,
		[string]$Rule
	)

	Assert-Rule ($Failures.Count -eq 0) $Rule $Failures
}

function Assert-Equal {
	param(
		[object]$Actual,
		[object]$Expected,
		[string]$Rule
	)

	Assert-Rule ([string]$Actual -ceq [string]$Expected) $Rule @(
		"actual=$Actual expected=$Expected"
	)
}

function Invoke-Generator {
	param(
		[string]$OutputDirectory,
		[string]$InputStagePath
	)

	$args = @(
		'-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
		'-File', $generatorPath,
		'-BookDesignPath', $designPath,
		'-StagePoolPath', $InputStagePath,
		'-PathsPath', $pathsPath,
		'-RealmsPath', $realmsPath,
		'-OutputDirectory', $OutputDirectory
	)
	$previousErrorAction = $ErrorActionPreference
	try {
		$ErrorActionPreference = 'Continue'
		$output = @(& $powershellPath @args 2>&1)
		$exitCode = $LASTEXITCODE
	} finally {
		$ErrorActionPreference = $previousErrorAction
	}
	Assert-Equal $exitCode 0 'generator should succeed'
}

function Invoke-GeneratorExpectFailure {
	param(
		[string]$OutputDirectory,
		[string]$InputStagePath
	)

	$args = @(
		'-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
		'-File', $generatorPath,
		'-BookDesignPath', $designPath,
		'-StagePoolPath', $InputStagePath,
		'-PathsPath', $pathsPath,
		'-RealmsPath', $realmsPath,
		'-OutputDirectory', $OutputDirectory
	)
	$previousErrorAction = $ErrorActionPreference
	try {
		$ErrorActionPreference = 'Continue'
		$output = @(& $powershellPath @args 2>&1)
		$exitCode = $LASTEXITCODE
	} finally {
		$ErrorActionPreference = $previousErrorAction
	}
	Assert-Rule ($exitCode -ne 0) 'corrupted stage-pool input should be rejected' @()
}

function Assert-OutputFiles {
	param([string]$Directory)

	$missing = New-Object 'System.Collections.Generic.List[string]'
	foreach ($name in $outputNames) {
		$path = Join-Path $Directory $name
		if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
			Add-Failure $missing $path
		}
	}
	Assert-NoFailures $missing 'required output files'
}

function Read-OutputRows {
	param([string]$Path)

	return @(Import-Csv -LiteralPath $Path -Encoding UTF8)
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
		if (-not ($id.Length -le 96 -and $id -match '^[a-z][a-z0-9_]*$' -and
			-not $id.StartsWith('_') -and -not $id.EndsWith('_') -and -not $id.Contains('__'))) {
			Add-Failure $Illegal "$Label=$id"
		}
		if ($seen.ContainsKey($id)) {
			Add-Failure $Duplicate "$Label=$id"
		} else {
			$seen.Add($id, $true)
		}
	}
}

function Assert-OutputSet {
	param([string]$Directory)

	Assert-OutputFiles $Directory

	$techniques = @(Read-OutputRows (Join-Path $Directory 'technique_definitions.csv'))
	$chapters = @(Read-OutputRows (Join-Path $Directory 'technique_chapters.csv'))
	$items = @(Read-OutputRows (Join-Path $Directory 'item_definitions.csv'))
	$pools = @(Read-OutputRows (Join-Path $Directory 'stage_book_pool_entries.csv'))
	$maps = @(Read-OutputRows (Join-Path $Directory 'book_id_map.csv'))

	$countFailures = New-Object 'System.Collections.Generic.List[string]'
	$expectedCounts = @{
		techniques = 124
		chapters = 124
		items = 124
		pools = 120
		maps = 124
	}
	$actualCounts = @{
		techniques = $techniques.Count
		chapters = $chapters.Count
		items = $items.Count
		pools = $pools.Count
		maps = $maps.Count
	}
	foreach ($name in $expectedCounts.Keys) {
		if ($actualCounts[$name] -ne $expectedCounts[$name]) {
			Add-Failure $countFailures "$name actual=$($actualCounts[$name]) expected=$($expectedCounts[$name])"
		}
	}
	Assert-NoFailures $countFailures 'candidate counts'

	$illegalIds = New-Object 'System.Collections.Generic.List[string]'
	$duplicateIds = New-Object 'System.Collections.Generic.List[string]'
	Add-IdFailures $techniques 'technique_id' 'technique' $illegalIds $duplicateIds
	Add-IdFailures $chapters 'chapter_id' 'chapter' $illegalIds $duplicateIds
	Add-IdFailures $items 'item_id' 'item' $illegalIds $duplicateIds
	$uniquePoolRows = @($pools | Group-Object pool_id | ForEach-Object { $_.Group[0] })
	Add-IdFailures $uniquePoolRows 'pool_id' 'pool' $illegalIds $duplicateIds
	Assert-NoFailures $illegalIds 'ID legality'
	Assert-NoFailures $duplicateIds 'ID uniqueness'

	$techniquePropertyFailures = New-Object 'System.Collections.Generic.List[string]'
	$chapterPropertyFailures = New-Object 'System.Collections.Generic.List[string]'
	$itemPropertyFailures = New-Object 'System.Collections.Generic.List[string]'
	$referenceFailures = New-Object 'System.Collections.Generic.List[string]'
	$poolOriginFailures = New-Object 'System.Collections.Generic.List[string]'
	$poolRealmFailures = New-Object 'System.Collections.Generic.List[string]'

	$techniqueById = @{}
	$chapterById = @{}
	$itemById = @{}
	$realmRankById = @{}
	foreach ($row in @(Import-Csv -LiteralPath $realmsPath -Encoding UTF8)) {
		$realmRankById.Add([string]$row.realm_id, [int]$row.rank)
	}
	foreach ($row in $techniques) {
		$techniqueById.Add($row.technique_id, $row)
		if ([string]$row.chapter_count -cne '1') {
			Add-Failure $techniquePropertyFailures "$($row.technique_id) chapter_count=$($row.chapter_count)"
		}
		if ([string]$row.compatible_path_ids -ceq '') {
			Add-Failure $techniquePropertyFailures "$($row.technique_id) compatible_path_ids empty"
		}
	}
	foreach ($row in $chapters) {
		if (-not $techniqueById.ContainsKey($row.technique_id)) {
			Add-Failure $referenceFailures "chapter=$($row.chapter_id) technique=$($row.technique_id)"
		}
		if ([string]$row.volume_index -cne '1') {
			Add-Failure $chapterPropertyFailures "$($row.chapter_id) volume_index=$($row.volume_index)"
		}
		if ([string]$row.chapter_index -cne '1') {
			Add-Failure $chapterPropertyFailures "$($row.chapter_id) chapter_index=$($row.chapter_index)"
		}
		$chapterById.Add($row.chapter_id, $row)
	}
	foreach ($row in $items) {
		if ([string]$row.item_category -cne 'technique_manual') {
			Add-Failure $itemPropertyFailures "$($row.item_id) item_category=$($row.item_category)"
		}
		if ([string]$row.is_stackable -cne 'false') {
			Add-Failure $itemPropertyFailures "$($row.item_id) is_stackable=$($row.is_stackable)"
		}
		if ([string]$row.max_stack -cne '1') {
			Add-Failure $itemPropertyFailures "$($row.item_id) max_stack=$($row.max_stack)"
		}
		if ([string]$row.container_capacity -cne '0') {
			Add-Failure $itemPropertyFailures "$($row.item_id) container_capacity=$($row.container_capacity)"
		}
		if (-not $chapterById.ContainsKey($row.content_chapter_ids)) {
			Add-Failure $referenceFailures "item=$($row.item_id) chapter=$($row.content_chapter_ids)"
		}
		$itemById.Add($row.item_id, $row)
	}

	Assert-NoFailures $techniquePropertyFailures 'technique properties'
	Assert-NoFailures $chapterPropertyFailures 'chapter properties'
	Assert-NoFailures $itemPropertyFailures 'item properties'

	$poolGroups = @{}
	foreach ($row in $pools) {
		if (-not $itemById.ContainsKey($row.book_item_id)) {
			Add-Failure $referenceFailures "pool=$($row.pool_id) item=$($row.book_item_id)"
		}
		if (-not $techniqueById.ContainsKey($row.technique_id)) {
			Add-Failure $referenceFailures "pool=$($row.pool_id) technique=$($row.technique_id)"
		}
		if (-not ($row.origin -ceq 'path' -or $row.origin -ceq 'shared')) {
			Add-Failure $poolOriginFailures "pool=$($row.pool_id) origin=$($row.origin)"
		}
		if ($techniqueById.ContainsKey($row.technique_id)) {
			$techniqueRealmId = [string]$techniqueById[$row.technique_id].realm_id
			if (-not $realmRankById.ContainsKey([string]$row.target_realm_id) -or
				-not $realmRankById.ContainsKey($techniqueRealmId)) {
				Add-Failure $poolRealmFailures "pool=$($row.pool_id) technique=$($row.technique_id) realm reference missing"
			} elseif ([int]$realmRankById[$techniqueRealmId] -ne [int]$realmRankById[[string]$row.target_realm_id] - 1) {
				Add-Failure $poolRealmFailures "pool=$($row.pool_id) technique=$($row.technique_id) technique_rank=$($realmRankById[$techniqueRealmId]) target_rank=$($realmRankById[[string]$row.target_realm_id])"
			}
		}
		$key = "$($row.pool_id)|$($row.path_id)|$($row.target_realm_id)"
		if (-not $poolGroups.ContainsKey($key)) {
			$poolGroups.Add($key, (New-Object 'System.Collections.Generic.List[object]'))
		}
		[void]$poolGroups[$key].Add($row)
	}

	foreach ($row in $maps) {
		if (-not $techniqueById.ContainsKey($row.technique_id)) {
			Add-Failure $referenceFailures "map=$($row.book_id) technique=$($row.technique_id)"
		}
		if (-not $chapterById.ContainsKey($row.chapter_id)) {
			Add-Failure $referenceFailures "map=$($row.book_id) chapter=$($row.chapter_id)"
		}
		if (-not $itemById.ContainsKey($row.book_item_id)) {
			Add-Failure $referenceFailures "map=$($row.book_id) item=$($row.book_item_id)"
		}
	}
	Assert-NoFailures $referenceFailures 'reference closure'
	Assert-NoFailures $poolOriginFailures 'pool origins'

	$poolCountFailures = New-Object 'System.Collections.Generic.List[string]'
	$poolSizeFailures = New-Object 'System.Collections.Generic.List[string]'
	$poolIndexFailures = New-Object 'System.Collections.Generic.List[string]'
	$poolBalanceFailures = New-Object 'System.Collections.Generic.List[string]'
	if ($poolGroups.Count -ne 12) {
		Add-Failure $poolCountFailures "actual=$($poolGroups.Count) expected=12"
	}
	foreach ($key in $poolGroups.Keys) {
		$entries = @($poolGroups[$key])
		if ($entries.Count -ne 10) {
			Add-Failure $poolSizeFailures "$key actual=$($entries.Count) expected=10"
		}
		if ($entries.Count -eq 10) {
			$indices = New-Object 'System.Collections.Generic.List[int]'
			$parseFailed = $false
			foreach ($entry in $entries) {
				$parsed = 0
				if ([int]::TryParse([string]$entry.pool_index, [ref]$parsed)) {
					[void]$indices.Add($parsed)
				} else {
					$parseFailed = $true
					Add-Failure $poolIndexFailures "$key pool_index=$($entry.pool_index)"
				}
			}
			if (-not $parseFailed -and (@($indices | Sort-Object) -join ',') -cne '1,2,3,4,5,6,7,8,9,10') {
				Add-Failure $poolIndexFailures "$key indices=$(@($indices | Sort-Object) -join ',')"
			}
		}
		$own = @($entries | Where-Object { $_.origin -ceq 'path' }).Count
		$shared = @($entries | Where-Object { $_.origin -ceq 'shared' }).Count
		if ($own -ne 6 -or $shared -ne 4) {
			Add-Failure $poolBalanceFailures "$key path=$own shared=$shared expected=6+4"
		}
	}
	Assert-NoFailures $poolCountFailures 'pool count'
	Assert-NoFailures $poolSizeFailures 'pool sizes'
	Assert-NoFailures $poolIndexFailures 'pool indices'
	Assert-NoFailures $poolBalanceFailures 'pool 6+4 balance'
	Assert-NoFailures $poolRealmFailures 'pool technique realm rank is target rank minus one'
}

function Assert-DeterministicOutputs {
	param(
		[string]$DirectoryOne,
		[string]$DirectoryTwo
	)

	$hashFailures = New-Object 'System.Collections.Generic.List[string]'
	foreach ($name in $outputNames) {
		$pathOne = Join-Path $DirectoryOne $name
		$pathTwo = Join-Path $DirectoryTwo $name
		$hashOne = (Get-FileHash -LiteralPath $pathOne -Algorithm SHA256).Hash
		$hashTwo = (Get-FileHash -LiteralPath $pathTwo -Algorithm SHA256).Hash
		if ($hashOne -cne $hashTwo) {
			Add-Failure $hashFailures "$name"
		}
	}
	Assert-NoFailures $hashFailures 'deterministic SHA-256 hashes'
}

$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/')
$testRoot = Join-Path $tempRoot ('batch2_books_generator_' + [Guid]::NewGuid().ToString('N'))
$tempPrefix = $tempRoot + [IO.Path]::DirectorySeparatorChar
Assert-Rule ($testRoot.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase)) 'test directory below TEMP' @()

try {
	New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
	$outputOne = Join-Path $testRoot 'output_one'
	$outputTwo = Join-Path $testRoot 'output_two'
	Invoke-Generator $outputOne $stagePath
	Invoke-Generator $outputTwo $stagePath

	Assert-OutputSet $outputOne
	Assert-OutputFiles $outputTwo
	Assert-DeterministicOutputs $outputOne $outputTwo

	$corruptStage = Join-Path $testRoot 'stage_book_pools_corrupt.csv'
	Copy-Item -LiteralPath $stagePath -Destination $corruptStage
	$stageText = [IO.File]::ReadAllText($corruptStage, (New-Object System.Text.UTF8Encoding($false)))
	$corruptText = $stageText -replace '(?m)^(path_[^,\r\n]*,[^,\r\n]*,\d+,[^,\r\n]*,)1,', '${1}99,'
	Assert-Rule ($corruptText -cne $stageText) 'corrupt copy changed' @()
	[IO.File]::WriteAllText($corruptStage, $corruptText, (New-Object System.Text.UTF8Encoding($false)))
	Invoke-GeneratorExpectFailure (Join-Path $testRoot 'rejected_output') $corruptStage

	Write-Output "PASS checks=$checkCount"
} finally {
	if ($null -ne $testRoot -and (Test-Path -LiteralPath $testRoot -PathType Container)) {
		$resolvedRoot = [IO.Path]::GetFullPath((Resolve-Path -LiteralPath $testRoot).Path).TrimEnd('\', '/')
		Assert-Rule ($resolvedRoot -ceq $testRoot.TrimEnd('\', '/')) 'cleanup path exact' @()
		Assert-Rule ($resolvedRoot.StartsWith($tempPrefix.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar,
			[StringComparison]::OrdinalIgnoreCase)) 'cleanup path below TEMP' @()
		Remove-Item -LiteralPath $testRoot -Recurse -Force
	}
}
