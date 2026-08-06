[CmdletBinding()]
param()

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$wrapper = Join-Path $PSScriptRoot 'run_luna_worker.ps1'
. $wrapper

$assertions = 0
function Assert-True {
    param([bool]$Condition, [string]$Message)
    $script:assertions++
    if (-not $Condition) { throw "Assertion failed: $Message" }
}

function Assert-Equal {
    param($Expected, $Actual, [string]$Message)
    $script:assertions++
    if ($Expected -ne $Actual) { throw "Assertion failed: $Message. Expected=[$Expected] Actual=[$Actual]" }
}

$tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\')
$testRoot = Join-Path $tempRoot ('luna-worker-wrapper-test-' + [guid]::NewGuid().ToString('N'))

try {
    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

    Assert-Equal 'file.txt' (ConvertTo-AllowedRule 'file.txt') 'exact rule normalization'
    Assert-Equal 'src/' (ConvertTo-AllowedRule 'src\') 'directory rule normalization'
    Assert-True (Test-RepositoryPathAllowed 'file.txt' @('file.txt')) 'exact file must match'
    Assert-True (-not (Test-RepositoryPathAllowed 'file.txt.bak' @('file.txt'))) 'exact file must not prefix-match'
    Assert-True (Test-RepositoryPathAllowed 'src/deep/file.gd' @('src/')) 'directory descendant must match'
    Assert-True (-not (Test-RepositoryPathAllowed 'src2/file.gd' @('src/'))) 'directory sibling must not match'
    $unsafeRejected = $false
    try { ConvertTo-AllowedRule '../outside.txt' | Out-Null } catch { $unsafeRejected = $true }
    Assert-True $unsafeRejected 'parent traversal must be rejected'

    $safePath = Get-ChildSafePath 'C:\Alpha;C:\Users\x\AppData\Local\Microsoft\WindowsApps;C:\Beta'
    Assert-True ($safePath -notmatch 'WindowsApps') 'child PATH must exclude WindowsApps'
    Assert-True ($safePath -match 'WindowsPowerShell') 'child PATH must include Windows PowerShell 5.1'

    $repo = Join-Path $testRoot 'repo'
    New-Item -ItemType Directory -Path $repo | Out-Null
    & git -C $repo init --quiet
    if ($LASTEXITCODE -ne 0) { throw 'Unable to initialize disposable Git repository.' }
    [System.IO.File]::WriteAllText((Join-Path $repo 'tracked.txt'), "before`n")
    & git -C $repo add tracked.txt
    if ($LASTEXITCODE -ne 0) { throw 'Unable to stage disposable fixture.' }

    $before = Get-GitVisibleManifest $repo
    [System.IO.File]::WriteAllText((Join-Path $repo 'tracked.txt'), "after`n")
    $unicodeFileName = ([string][char]0x65B0) + ([char]0x6587) + ([char]0x4EF6) + '.txt'
    [System.IO.File]::WriteAllText((Join-Path $repo $unicodeFileName), "unicode`n")
    $after = Get-GitVisibleManifest $repo
    $changes = @(Compare-FileManifest $before $after)
    Assert-True (($changes.Path -contains 'tracked.txt')) 'modified dirty-capable tracked file must be detected'
    Assert-True (($changes.Path -contains $unicodeFileName)) 'Unicode untracked file must be detected'

    $taskName = ([string][char]0x4EFB) + ([char]0x52A1) + ([char]0x5361) + '.md'
    $task = Join-Path $testRoot $taskName
    $unicodeText = ([string][char]0x76EE) + ([char]0x6807) + ':' + ([char]0x4FDD) + ([char]0x7559) +
        ([char]0x4E2D) + ([char]0x6587) + ' multiline' + "`n" + ([char]0x7B2C) + ([char]0x4E8C) + ([char]0x884C)
    Write-Utf8File $task $unicodeText
    $prompt = New-WorkerPrompt -TaskText ([System.IO.File]::ReadAllText($task, [System.Text.Encoding]::UTF8)) -SelectedMode PatchOnly -Rules @('src/')
    Assert-True ($prompt.Contains($unicodeText)) 'Unicode multiline task must survive prompt construction'
    Assert-True ($prompt.Contains('complete unified diff')) 'PatchOnly envelope must require a diff'

    $missingAllowedRejected = $false
    try {
        $result = Invoke-LunaWorkerMain -TaskFile $task -WorkDir $repo -Mode WorkspaceWrite -AllowedPath @() -CodexPath (Join-Path $testRoot 'missing-codex.exe') -OutputDirectory (Join-Path $testRoot 'missing-allowed-run')
        $missingAllowedRejected = ($result -eq 10)
    } catch { $missingAllowedRejected = $true }
    Assert-True $missingAllowedRejected 'WorkspaceWrite without AllowedPath must fail before a model call'

    $insideOutputRejected = $false
    try {
        $insideResult = Invoke-LunaWorkerMain -WorkDir $repo -Mode ReadOnly -CodexPath (Join-Path $testRoot 'missing-codex.exe') -OutputDirectory (Join-Path $repo 'worker-output') -PreflightOnly
        $insideOutputRejected = ($insideResult -eq 10)
    } catch { $insideOutputRejected = $true }
    Assert-True $insideOutputRejected 'OutputDirectory inside the repository must be rejected before CLI launch'

    $fakeSource = @'
using System;
using System.IO;
using System.Text;
public static class FakeCodex {
    public static int Main(string[] args) {
        Console.InputEncoding = new UTF8Encoding(false);
        Console.OutputEncoding = new UTF8Encoding(false);
        if (args.Length == 1 && args[0] == "--version") {
            Console.WriteLine("codex-cli fake-1.0");
            return 0;
        }
        if (args.Length == 2 && args[0] == "login" && args[1] == "status") {
            Console.WriteLine("Logged in using fake credentials");
            return 0;
        }
        if (args.Length > 0 && args[0] == "exec") {
            string prompt = Console.In.ReadToEnd();
            string capture = Environment.GetEnvironmentVariable("FAKE_CODEX_CAPTURE");
            if (!String.IsNullOrEmpty(capture)) File.WriteAllText(capture, prompt, new UTF8Encoding(false));
            string workDir = null;
            string lastMessage = null;
            for (int i = 0; i + 1 < args.Length; i++) {
                if (args[i] == "-C") workDir = args[i + 1];
                if (args[i] == "-o") lastMessage = args[i + 1];
            }
            string mutate = Environment.GetEnvironmentVariable("FAKE_CODEX_MUTATE");
            if (!String.IsNullOrEmpty(mutate) && !String.IsNullOrEmpty(workDir)) {
                string target = Path.Combine(workDir, mutate.Replace('/', Path.DirectorySeparatorChar));
                Directory.CreateDirectory(Path.GetDirectoryName(target));
                File.WriteAllText(target, "fake worker change\n", new UTF8Encoding(false));
            }
            if (!String.IsNullOrEmpty(lastMessage)) {
                Directory.CreateDirectory(Path.GetDirectoryName(lastMessage));
                File.WriteAllText(lastMessage, "FAKE_LUNA_OK\n", new UTF8Encoding(false));
            }
            Console.WriteLine("{\"type\":\"turn.completed\",\"fake\":true}");
            return 0;
        }
        Console.Error.WriteLine("unexpected fake codex arguments");
        return 9;
    }
}
'@
    $fakeCodex = Join-Path $testRoot 'fake-codex.exe'
    Add-Type -TypeDefinition $fakeSource -Language CSharp -OutputAssembly $fakeCodex -OutputType ConsoleApplication

    $originalPath = $env:PATH
    $preflightRun = Join-Path $testRoot 'preflight-run'
    $env:FAKE_CODEX_CAPTURE = Join-Path $testRoot 'preflight-must-not-exec.txt'
    $preflightResult = Invoke-LunaWorkerMain -WorkDir $repo -Mode ReadOnly -CodexPath $fakeCodex -OutputDirectory $preflightRun -PreflightOnly
    Assert-Equal 0 $preflightResult 'preflight must pass with fake CLI'
    Assert-True (-not (Test-Path -LiteralPath $env:FAKE_CODEX_CAPTURE)) 'preflight must not execute a model turn'
    Assert-True (Test-Path -LiteralPath (Join-Path $preflightRun 'metadata.json')) 'preflight evidence must exist'
    Assert-Equal $originalPath $env:PATH 'preflight must restore parent PATH'

    $disabledRun = Join-Path $testRoot 'disabled-run'
    $env:FAKE_CODEX_CAPTURE = Join-Path $testRoot 'disabled-must-not-exec.txt'
    $disabledResult = Invoke-LunaWorkerMain -TaskFile $task -WorkDir $repo -Mode PatchOnly -AllowedPath @('src/') -CodexPath $fakeCodex -OutputDirectory $disabledRun
    Assert-Equal 13 $disabledResult 'missing local state must block a real worker call'
    Assert-True (-not (Test-Path -LiteralPath $env:FAKE_CODEX_CAPTURE)) 'disabled channel must not execute the fake model turn'

    $localStateDirectory = Join-Path $repo '.codex'
    New-Item -ItemType Directory -Path $localStateDirectory -Force | Out-Null
    Write-Utf8File (Join-Path $localStateDirectory 'hybrid-model.state') "enabled-v1`n"

    $capture = Join-Path $testRoot 'captured-prompt.md'
    $env:FAKE_CODEX_CAPTURE = $capture
    $env:FAKE_CODEX_MUTATE = $null
    $patchRun = Join-Path $testRoot 'patch-run'
    $patchResult = Invoke-LunaWorkerMain -TaskFile $task -WorkDir $repo -Mode PatchOnly -AllowedPath @('src/') -CodexPath $fakeCodex -OutputDirectory $patchRun
    Assert-Equal 0 $patchResult 'PatchOnly fake execution must pass'
    Assert-True (([System.IO.File]::ReadAllText($capture, [System.Text.Encoding]::UTF8)).Contains($unicodeText)) 'Unicode must survive redirected stdin end to end'
    Assert-True (Test-Path -LiteralPath (Join-Path $patchRun 'events.jsonl')) 'event evidence must exist'
    Assert-True (Test-Path -LiteralPath (Join-Path $patchRun 'last-message.md')) 'final-message evidence must exist'
    Assert-Equal $originalPath $env:PATH 'PatchOnly run must restore parent PATH'

    $env:FAKE_CODEX_MUTATE = 'allowed/created.txt'
    $writeRun = Join-Path $testRoot 'allowed-write-run'
    $writeResult = Invoke-LunaWorkerMain -TaskFile $task -WorkDir $repo -Mode WorkspaceWrite -AllowedPath @('allowed/') -CodexPath $fakeCodex -OutputDirectory $writeRun
    Assert-Equal 0 $writeResult 'WorkspaceWrite directory-scoped change must pass'

    $env:FAKE_CODEX_MUTATE = 'outside.txt'
    $violationRun = Join-Path $testRoot 'violation-run'
    $violationResult = Invoke-LunaWorkerMain -TaskFile $task -WorkDir $repo -Mode WorkspaceWrite -AllowedPath @('allowed/') -CodexPath $fakeCodex -OutputDirectory $violationRun
    Assert-Equal 30 $violationResult 'out-of-scope change must return the stable scope exit code'
    Assert-True (Test-Path -LiteralPath (Join-Path $violationRun 'scope-violations.json')) 'scope violation evidence must exist'
    $violationEvidence = [System.IO.File]::ReadAllText((Join-Path $violationRun 'scope-violations.json'), [System.Text.Encoding]::UTF8)
    Assert-True ($violationEvidence.Contains('outside.txt')) 'scope evidence must name the violating path'
    Assert-Equal $originalPath $env:PATH 'scope failure must restore parent PATH'

    Write-Host "PASS: $assertions offline assertions. No model was called."
    exit 0
} finally {
    $env:FAKE_CODEX_CAPTURE = $null
    $env:FAKE_CODEX_MUTATE = $null
    if (Test-Path -LiteralPath $testRoot) {
        $resolved = [System.IO.Path]::GetFullPath($testRoot)
        if (-not $resolved.StartsWith($tempRoot + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to remove non-temp path: $resolved"
        }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
