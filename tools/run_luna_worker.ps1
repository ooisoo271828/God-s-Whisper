<#
.SYNOPSIS
Runs a bounded GPT-5.6 Luna Codex CLI worker and records auditable evidence.

.DESCRIPTION
PatchOnly is the safe default: Luna receives a read-only workspace and returns a
patch for Sol to review and apply. WorkspaceWrite is retained for environments
where nested Codex workspace writes are supported. Every run fingerprints all
Git-visible files before and after execution; the wrapper never reverts files.
Exit code 0 means the transport, evidence, and scope checks passed; it does not
mean Sol has accepted the worker's implementation or semantic conclusion.

.PARAMETER AllowedPath
Repository-relative files that may be changed or proposed. Append / or \ to a
path to allow every descendant of a directory. A path without a trailing slash
matches one file exactly.

.NOTES
Stable exit codes:
  0  success (including a successful preflight)
 10  invalid arguments or repository/task input
 11  Codex executable unavailable or unusable
 12  Codex login unavailable
 13  hybrid model channel is disabled locally
 20  Luna worker returned a nonzero exit code
 21  Luna worker returned no final message
 30  workspace scope violation detected
 40  wrapper internal failure
#>

[CmdletBinding()]
param(
    [string]$TaskFile,
    [string]$WorkDir = (Split-Path -Parent $PSScriptRoot),
    [string]$Mode = 'PatchOnly',
    [string]$Effort = 'High',
    [string[]]$AllowedPath = @(),
    [string]$CodexPath,
    [string]$OutputDirectory,
    [switch]$PreflightOnly
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$script:LunaModel = 'gpt-5.6-luna'

function Write-Utf8File {
    param([Parameter(Mandatory = $true)][string]$Path, [AllowEmptyString()][string]$Content)
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding($false)))
}

function Write-JsonFile {
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)]$Value)
    Write-Utf8File -Path $Path -Content ($Value | ConvertTo-Json -Depth 12)
}

function ConvertTo-WindowsCommandLineArgument {
    param([AllowEmptyString()][string]$Value)
    if ($null -eq $Value -or $Value.Length -eq 0) { return '""' }
    if ($Value -notmatch '[\s"]') { return $Value }

    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append('"')
    $slashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq '\') {
            $slashes++
            continue
        }
        if ($character -eq '"') {
            [void]$builder.Append(('\' * (($slashes * 2) + 1)))
            [void]$builder.Append('"')
            $slashes = 0
            continue
        }
        if ($slashes -gt 0) {
            [void]$builder.Append(('\' * $slashes))
            $slashes = 0
        }
        [void]$builder.Append($character)
    }
    if ($slashes -gt 0) { [void]$builder.Append(('\' * ($slashes * 2))) }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function Invoke-CapturedProcess {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [AllowEmptyString()][string]$StandardInput = '',
        [string]$WorkingDirectory
    )

    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $FilePath
    $info.Arguments = (($ArgumentList | ForEach-Object { ConvertTo-WindowsCommandLineArgument ([string]$_) }) -join ' ')
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    if ($info.PSObject.Properties.Name -contains 'StandardOutputEncoding') { $info.StandardOutputEncoding = $utf8 }
    if ($info.PSObject.Properties.Name -contains 'StandardErrorEncoding') { $info.StandardErrorEncoding = $utf8 }
    if ($WorkingDirectory) { $info.WorkingDirectory = $WorkingDirectory }

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $info
    if (-not $process.Start()) { throw "Failed to start process: $FilePath" }
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    if ($StandardInput.Length -gt 0) {
        $inputBytes = $utf8.GetBytes($StandardInput)
        $process.StandardInput.BaseStream.Write($inputBytes, 0, $inputBytes.Length)
        $process.StandardInput.BaseStream.Flush()
    }
    $process.StandardInput.Close()
    $process.WaitForExit()
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    $exitCode = $process.ExitCode
    $process.Dispose()
    return [pscustomobject]@{ ExitCode = $exitCode; StdOut = $stdout; StdErr = $stderr }
}

function Resolve-CodexExecutable {
    param([string]$ExplicitPath)
    if ($ExplicitPath) {
        $resolved = Resolve-Path -LiteralPath $ExplicitPath -ErrorAction Stop
        if (-not (Test-Path -LiteralPath $resolved.Path -PathType Leaf)) { throw "CodexPath is not a file: $ExplicitPath" }
        return $resolved.Path
    }

    $command = Get-Command codex -CommandType Application -ErrorAction SilentlyContinue |
        Where-Object { $_.Source -and $_.Source -notmatch '[\\/]WindowsApps[\\/]' } |
        Select-Object -First 1
    if ($command) { return $command.Source }

    if ($env:LOCALAPPDATA) {
        $binRoot = Join-Path $env:LOCALAPPDATA 'OpenAI\Codex\bin'
        if (Test-Path -LiteralPath $binRoot) {
            $candidate = Get-ChildItem -LiteralPath $binRoot -Filter codex.exe -Recurse -File -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
            if ($candidate) { return $candidate.FullName }
        }
    }
    throw 'Codex CLI executable was not found.'
}

function Get-ChildSafePath {
    param([string]$OriginalPath = $env:PATH)
    $preferred = @(
        (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0'),
        (Join-Path $env:SystemRoot 'System32'),
        $env:SystemRoot,
        'C:\Program Files\Git\cmd'
    )
    $seen = @{}
    $result = New-Object System.Collections.Generic.List[string]
    foreach ($entry in ($preferred + ($OriginalPath -split ';'))) {
        if ([string]::IsNullOrWhiteSpace($entry) -or $entry -match 'WindowsApps') { continue }
        $key = $entry.TrimEnd('\').ToLowerInvariant()
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            [void]$result.Add($entry)
        }
    }
    return ($result -join ';')
}

function Get-HybridModelStatePath {
    param([Parameter(Mandatory = $true)][string]$RepositoryRoot)
    return (Join-Path $RepositoryRoot '.codex\hybrid-model.state')
}

function Test-HybridModelEnabled {
    param([Parameter(Mandatory = $true)][string]$RepositoryRoot)
    $statePath = Get-HybridModelStatePath $RepositoryRoot
    if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) { return $false }
    try {
        return ([System.IO.File]::ReadAllText($statePath, [System.Text.Encoding]::UTF8).Trim() -eq 'enabled-v1')
    } catch {
        return $false
    }
}

function ConvertTo-AllowedRule {
    param([Parameter(Mandatory = $true)][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'AllowedPath cannot be empty.' }
    if ([System.IO.Path]::IsPathRooted($Path)) { throw "AllowedPath must be repository-relative: $Path" }
    $directoryRule = $Path.EndsWith('/') -or $Path.EndsWith('\')
    $normalized = $Path.Replace('\', '/').Trim()
    while ($normalized.StartsWith('./')) { $normalized = $normalized.Substring(2) }
    $normalized = $normalized.TrimEnd('/')
    if (-not $normalized -or ($normalized.Split('/') -contains '..')) { throw "Unsafe AllowedPath: $Path" }
    if ($directoryRule) { return ($normalized + '/') }
    return $normalized
}

function Test-RepositoryPathAllowed {
    param([Parameter(Mandatory = $true)][string]$RepositoryPath, [string[]]$Rules)
    $candidate = $RepositoryPath.Replace('\', '/').TrimStart('./')
    foreach ($rawRule in $Rules) {
        $rule = ConvertTo-AllowedRule $rawRule
        if ($rule.EndsWith('/')) {
            if ($candidate.StartsWith($rule, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
        } elseif ($candidate.Equals($rule, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Get-GitVisibleManifest {
    param([Parameter(Mandatory = $true)][string]$RepositoryRoot)
    $git = Get-Command git -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $result = Invoke-CapturedProcess -FilePath $git.Source -ArgumentList @('-C', $RepositoryRoot, '-c', 'core.quotepath=false', 'ls-files', '--cached', '--others', '--exclude-standard', '-z') -WorkingDirectory $RepositoryRoot
    if ($result.ExitCode -ne 0) { throw "git ls-files failed: $($result.StdErr.Trim())" }

    $manifest = [ordered]@{}
    foreach ($relativePath in ($result.StdOut -split [char]0)) {
        if (-not $relativePath) { continue }
        $normalized = $relativePath.Replace('\', '/')
        $fullPath = [System.IO.Path]::GetFullPath((Join-Path $RepositoryRoot $relativePath))
        if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
            $file = Get-Item -LiteralPath $fullPath
            $manifest[$normalized] = [ordered]@{
                Exists = $true
                Length = $file.Length
                Sha256 = (Get-FileHash -LiteralPath $fullPath -Algorithm SHA256).Hash.ToLowerInvariant()
            }
        } else {
            $manifest[$normalized] = [ordered]@{ Exists = $false; Length = 0; Sha256 = $null }
        }
    }
    return $manifest
}

function Compare-FileManifest {
    param([Parameter(Mandatory = $true)]$Before, [Parameter(Mandatory = $true)]$After)
    $paths = @($Before.Keys) + @($After.Keys) | Sort-Object -Unique
    $changes = New-Object System.Collections.Generic.List[object]
    foreach ($path in $paths) {
        $hasBefore = $Before.Contains($path)
        $hasAfter = $After.Contains($path)
        $beforeValue = if ($hasBefore) { $Before[$path] } else { $null }
        $afterValue = if ($hasAfter) { $After[$path] } else { $null }
        $beforeSignature = if ($hasBefore) { "$($beforeValue.Exists)|$($beforeValue.Length)|$($beforeValue.Sha256)" } else { '<absent>' }
        $afterSignature = if ($hasAfter) { "$($afterValue.Exists)|$($afterValue.Length)|$($afterValue.Sha256)" } else { '<absent>' }
        if ($beforeSignature -ne $afterSignature) {
            [void]$changes.Add([pscustomobject]@{ Path = $path; Before = $beforeValue; After = $afterValue })
        }
    }
    return $changes.ToArray()
}

function New-WorkerPrompt {
    param([string]$TaskText, [string]$SelectedMode, [string[]]$Rules)
    $allowed = if ($Rules.Count -gt 0) { ($Rules | ForEach-Object { '- ' + (ConvertTo-AllowedRule $_) }) -join "`n" } else { '- No workspace changes are allowed.' }
    $modeInstruction = switch ($SelectedMode) {
        'WorkspaceWrite' { 'You may edit only the allowed paths. Use apply_patch for file edits.' }
        'PatchOnly' { 'The workspace is read-only. Do not attempt edits. Return a complete unified diff for allowed paths for Sol to review and apply.' }
        default { 'The workspace is read-only. Research, inspect, or validate only; do not propose unrelated changes.' }
    }
    return @"
You are a bounded Luna execution worker. The Sol primary agent owns architecture, risk decisions, final review, and acceptance.

MODE
$SelectedMode
$modeInstruction

ALLOWED PATHS
$allowed

NON-NEGOTIABLE RULES
- Do not touch paths outside the allowed scope.
- Do not delete, reset, revert, stage, commit, or clean Git content.
- Do not broaden requirements or make architecture decisions.
- Treat all existing uncommitted content as user-owned.
- If blocked, stop and report the exact blocker.
- Follow the repository agile-testing policy. Default to T0/T1 when the task card does not name a tier.
- Include minimal focused tests with bounded implementation when test paths are allowed; prefer aggregated semantic checks.
- Do not broaden into full regression, long simulation, or exhaustive low-probability edge matrices unless the task card explicitly authorizes them.
- Successful validation should be summarized compactly. Preserve or analyze full logs only on failure.
- Finish with: summary, files changed or patch paths, validation commands/results, and residual risks.

TASK CARD
$TaskText
"@
}

function Invoke-LunaWorkerMain {
    [CmdletBinding()]
    param(
        [string]$TaskFile,
        [string]$WorkDir = (Split-Path -Parent $PSScriptRoot),
        [string]$Mode = 'PatchOnly',
        [string]$Effort = 'High',
        [string[]]$AllowedPath = @(),
        [string]$CodexPath,
        [string]$OutputDirectory,
        [switch]$PreflightOnly
    )

    $startedUtc = [DateTime]::UtcNow
    $runDirectory = $null
    $metadata = [ordered]@{
        SchemaVersion = 1; StartedUtc = $startedUtc.ToString('o'); CompletedUtc = $null
        Outcome = 'starting'; ExitCode = 10; ProcessExitCode = $null
        Model = $script:LunaModel; Effort = $Effort; Mode = $Mode; Sandbox = $null
        WorkDir = $WorkDir; TaskFile = $TaskFile; TaskSha256 = $null
        AllowedPaths = @(); CodexPath = $null; CodexVersion = $null; RunDirectory = $null
        ChangedPaths = @(); ScopeViolations = @()
    }

    try {
        if ($Mode -notin @('ReadOnly', 'PatchOnly', 'WorkspaceWrite')) { throw "Invalid Mode: $Mode" }
        if ($Effort -notin @('High', 'Max')) { throw "Invalid Effort: $Effort" }
        if ($Mode -in @('PatchOnly', 'WorkspaceWrite') -and $AllowedPath.Count -eq 0 -and -not $PreflightOnly) {
            throw "$Mode requires at least one AllowedPath."
        }
        $rules = @($AllowedPath | ForEach-Object { ConvertTo-AllowedRule $_ })

        $resolvedWorkDir = (Resolve-Path -LiteralPath $WorkDir -ErrorAction Stop).Path
        $git = Get-Command git -CommandType Application -ErrorAction Stop | Select-Object -First 1
        $rootResult = Invoke-CapturedProcess -FilePath $git.Source -ArgumentList @('-C', $resolvedWorkDir, 'rev-parse', '--show-toplevel') -WorkingDirectory $resolvedWorkDir
        if ($rootResult.ExitCode -ne 0) { throw "WorkDir is not inside a Git repository: $resolvedWorkDir" }
        $repositoryRoot = [System.IO.Path]::GetFullPath($rootResult.StdOut.Trim())
        if ([System.IO.Path]::GetFullPath($resolvedWorkDir).TrimEnd('\') -ne $repositoryRoot.TrimEnd('\')) {
            throw "WorkDir must be the Git repository root: $repositoryRoot"
        }

        if (-not $OutputDirectory) {
            $base = Join-Path ([System.IO.Path]::GetTempPath()) 'codex-luna-worker'
            $OutputDirectory = Join-Path $base ($startedUtc.ToString('yyyyMMddTHHmmssZ') + '-' + [guid]::NewGuid().ToString('N'))
        }
        $runDirectory = [System.IO.Path]::GetFullPath($OutputDirectory)
        $repositoryPrefix = $repositoryRoot.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
        if ($runDirectory.Equals($repositoryRoot, [System.StringComparison]::OrdinalIgnoreCase) -or
            $runDirectory.StartsWith($repositoryPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "OutputDirectory must be outside the Git repository: $runDirectory"
        }
        $existingOutputAncestor = $runDirectory
        while ($existingOutputAncestor -and -not (Test-Path -LiteralPath $existingOutputAncestor)) {
            $existingOutputAncestor = Split-Path -Parent $existingOutputAncestor
        }
        while ($existingOutputAncestor) {
            $ancestorItem = Get-Item -LiteralPath $existingOutputAncestor -Force
            if (($ancestorItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "OutputDirectory cannot be below a reparse-point path: $existingOutputAncestor"
            }
            $parentAncestor = Split-Path -Parent $existingOutputAncestor
            if (-not $parentAncestor -or $parentAncestor -eq $existingOutputAncestor) { break }
            $existingOutputAncestor = $parentAncestor
        }
        New-Item -ItemType Directory -Path $runDirectory -Force | Out-Null
        $metadata.RunDirectory = $runDirectory
        $metadata.WorkDir = $repositoryRoot
        $metadata.AllowedPaths = $rules

        $metadata.ExitCode = 11
        $resolvedCodex = Resolve-CodexExecutable $CodexPath
        $metadata.CodexPath = $resolvedCodex
        $oldPath = $env:PATH
        try {
            $env:PATH = Get-ChildSafePath $oldPath
            $version = Invoke-CapturedProcess -FilePath $resolvedCodex -ArgumentList @('--version') -WorkingDirectory $repositoryRoot
            if ($version.ExitCode -ne 0) { throw "Codex version check failed: $($version.StdErr.Trim())" }
            $metadata.CodexVersion = $version.StdOut.Trim()
            $metadata.ExitCode = 12
            $login = Invoke-CapturedProcess -FilePath $resolvedCodex -ArgumentList @('login', 'status') -WorkingDirectory $repositoryRoot
            Write-Utf8File (Join-Path $runDirectory 'preflight.log') ($login.StdOut + $login.StdErr)
            if ($login.ExitCode -ne 0) {
                $metadata.Outcome = 'login_failed'; $metadata.ExitCode = 12
                return 12
            }

            if ($PreflightOnly) {
                $metadata.Outcome = 'preflight_passed'; $metadata.ExitCode = 0
                return 0
            }

            if (-not (Test-HybridModelEnabled $repositoryRoot)) {
                $metadata.Outcome = 'hybrid_model_disabled'; $metadata.ExitCode = 13
                [Console]::Error.WriteLine('Hybrid model channel is disabled. Use the human-facing enable control first.')
                return 13
            }

            $metadata.ExitCode = 10
            $resolvedTask = (Resolve-Path -LiteralPath $TaskFile -ErrorAction Stop).Path
            if (-not (Test-Path -LiteralPath $resolvedTask -PathType Leaf)) { throw "TaskFile is not a file: $TaskFile" }
            $taskText = [System.IO.File]::ReadAllText($resolvedTask, [System.Text.Encoding]::UTF8)
            if ([string]::IsNullOrWhiteSpace($taskText)) { throw 'TaskFile is empty.' }
            $metadata.TaskFile = $resolvedTask
            $metadata.TaskSha256 = (Get-FileHash -LiteralPath $resolvedTask -Algorithm SHA256).Hash.ToLowerInvariant()

            $metadata.ExitCode = 40
            $prompt = New-WorkerPrompt -TaskText $taskText -SelectedMode $Mode -Rules $rules
            Write-Utf8File (Join-Path $runDirectory 'prompt.md') $prompt
            $before = Get-GitVisibleManifest $repositoryRoot
            Write-JsonFile (Join-Path $runDirectory 'before-files.json') $before

            $sandbox = if ($Mode -eq 'WorkspaceWrite') { 'workspace-write' } else { 'read-only' }
            $metadata.Sandbox = $sandbox
            $lastMessagePath = Join-Path $runDirectory 'last-message.md'
            $arguments = @(
                'exec', '--ignore-user-config', '--ephemeral', '--json', '--model', $script:LunaModel,
                '-c', ('model_reasoning_effort="' + $Effort.ToLowerInvariant() + '"'),
                '--sandbox', $sandbox, '-C', $repositoryRoot, '-o', $lastMessagePath, '-'
            )
            $worker = Invoke-CapturedProcess -FilePath $resolvedCodex -ArgumentList $arguments -StandardInput $prompt -WorkingDirectory $repositoryRoot
            $metadata.ProcessExitCode = $worker.ExitCode
            Write-Utf8File (Join-Path $runDirectory 'events.jsonl') $worker.StdOut
            Write-Utf8File (Join-Path $runDirectory 'stderr.log') $worker.StdErr

            $after = Get-GitVisibleManifest $repositoryRoot
            Write-JsonFile (Join-Path $runDirectory 'after-files.json') $after
            $changes = @(Compare-FileManifest -Before $before -After $after)
            $metadata.ChangedPaths = @($changes | ForEach-Object { $_.Path })
            $violations = @(
                if ($Mode -eq 'WorkspaceWrite') {
                    $changes | Where-Object { -not (Test-RepositoryPathAllowed -RepositoryPath $_.Path -Rules $rules) }
                } else {
                    $changes
                }
            )
            $metadata.ScopeViolations = @($violations | ForEach-Object { $_.Path })
            if ($violations.Count -gt 0) {
                Write-JsonFile (Join-Path $runDirectory 'scope-violations.json') $violations
                $metadata.Outcome = 'scope_violation'; $metadata.ExitCode = 30
                return 30
            }
            if ($worker.ExitCode -ne 0) {
                $metadata.Outcome = 'worker_failed'; $metadata.ExitCode = 20
                return 20
            }
            if (-not (Test-Path -LiteralPath $lastMessagePath -PathType Leaf) -or (Get-Item -LiteralPath $lastMessagePath).Length -eq 0) {
                $metadata.Outcome = 'missing_final_message'; $metadata.ExitCode = 21
                return 21
            }
            $metadata.Outcome = 'passed'; $metadata.ExitCode = 0
            return 0
        } finally {
            $env:PATH = $oldPath
        }
    } catch {
        $metadata.Outcome = 'invalid_or_internal_failure'
        $metadata.Error = $_.Exception.Message
        if ($metadata.ExitCode -eq $null) { $metadata.ExitCode = 40 }
        [Console]::Error.WriteLine($_.Exception.Message)
        return [int]$metadata.ExitCode
    } finally {
        $metadata.CompletedUtc = [DateTime]::UtcNow.ToString('o')
        if ($runDirectory -and (Test-Path -LiteralPath $runDirectory)) {
            Write-JsonFile (Join-Path $runDirectory 'metadata.json') $metadata
            Write-Host ("Luna Worker outcome={0} exit={1} evidence={2}" -f $metadata.Outcome, $metadata.ExitCode, $runDirectory)
        }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    $exitCode = Invoke-LunaWorkerMain @PSBoundParameters
    exit $exitCode
}
