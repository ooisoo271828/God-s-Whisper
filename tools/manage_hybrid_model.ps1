[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Enable', 'Disable', 'Status')]
    [string]$Action
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$stateDirectory = Join-Path $repositoryRoot '.codex'
$statePath = Join-Path $stateDirectory 'hybrid-model.state'
$logPath = Join-Path $stateDirectory 'hybrid-model-control.log'
$wrapperPath = Join-Path $PSScriptRoot 'run_luna_worker.ps1'
$testPath = Join-Path $PSScriptRoot 'test_luna_worker_wrapper.ps1'
$ps5 = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

function Set-LocalState {
    param([Parameter(Mandatory = $true)][string]$Value)
    if (-not (Test-Path -LiteralPath $stateDirectory)) {
        New-Item -ItemType Directory -Path $stateDirectory -Force | Out-Null
    }
    $temporaryPath = $statePath + '.tmp.' + [guid]::NewGuid().ToString('N')
    try {
        [System.IO.File]::WriteAllText($temporaryPath, $Value + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $temporaryPath -Destination $statePath -Force
    } finally {
        if (Test-Path -LiteralPath $temporaryPath) { Remove-Item -LiteralPath $temporaryPath -Force }
    }
}

function Test-LocalEnabled {
    if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) { return $false }
    try { return ([System.IO.File]::ReadAllText($statePath, [System.Text.Encoding]::UTF8).Trim() -eq 'enabled-v1') }
    catch { return $false }
}

function Show-Status {
    if (Test-LocalEnabled) {
        Write-Host '【当前状态】混合模型：已开启' -ForegroundColor Green
        Write-Host '复杂工作由 Sol 负责；适合的明确任务可以交给 Luna。'
        Write-Host 'Luna 唯一生产入口：tools\run_luna_worker.ps1（默认 PatchOnly）。'
        Write-Host '不要使用桌面子代理调度器调用 Luna。'
    } else {
        Write-Host '【当前状态】混合模型：已关闭' -ForegroundColor Yellow
        Write-Host '新的 Luna 任务会被硬性拦截，不会产生 Luna 调用。'
    }
}

try {
    switch ($Action) {
        'Disable' {
            Set-LocalState 'disabled-v1'
            Write-Host ''
            Write-Host '混合模型已经关闭。' -ForegroundColor Green
            Write-Host '从现在开始，新的 Luna 任务都会被拦截。'
            Write-Host '如果已经有任务正在运行，本开关不会粗暴中止它。'
            Write-Host ''
            Show-Status
            exit 0
        }
        'Status' {
            Write-Host ''
            Show-Status
            Write-Host ''
            exit 0
        }
        'Enable' {
            if (-not (Test-Path -LiteralPath $stateDirectory)) {
                New-Item -ItemType Directory -Path $stateDirectory -Force | Out-Null
            }
            Set-LocalState 'disabled-v1'
            Write-Host ''
            Write-Host '正在开启混合模型，请稍候……' -ForegroundColor Cyan
            Write-Host '第 1 步：检查安全开关和文件保护。'
            $previousErrorAction = $ErrorActionPreference
            try {
                $ErrorActionPreference = 'Continue'
                & $ps5 -NoProfile -ExecutionPolicy Bypass -File $testPath *> $logPath
                $testExitCode = $LASTEXITCODE
            } finally {
                $ErrorActionPreference = $previousErrorAction
            }
            if ($testExitCode -ne 0) {
                Write-Host '开启失败：安全自检没有通过。混合模型仍保持关闭。' -ForegroundColor Red
                Write-Host ('详细记录：' + $logPath)
                exit 1
            }

            Write-Host '第 2 步：检查 Codex CLI 和登录状态。'
            $previousErrorAction = $ErrorActionPreference
            try {
                $ErrorActionPreference = 'Continue'
                & $ps5 -NoProfile -ExecutionPolicy Bypass -File $wrapperPath -WorkDir $repositoryRoot -Mode ReadOnly -PreflightOnly *>> $logPath
                $preflightExitCode = $LASTEXITCODE
            } finally {
                $ErrorActionPreference = $previousErrorAction
            }
            if ($preflightExitCode -ne 0) {
                Write-Host '开启失败：Codex CLI 或登录状态不可用。混合模型仍保持关闭。' -ForegroundColor Red
                Write-Host ('详细记录：' + $logPath)
                exit 2
            }

            Set-LocalState 'enabled-v1'
            Write-Host ''
            Write-Host '混合模型已经安全开启。' -ForegroundColor Green
            Write-Host '本次开启只做了本地检查，没有调用 Luna 模型。'
            Write-Host '后续 Luna 任务只允许通过 tools\run_luna_worker.ps1 发起。'
            Write-Host ''
            Show-Status
            exit 0
        }
    }
} catch {
    try { Set-LocalState 'disabled-v1' } catch {}
    Write-Host ''
    Write-Host '操作失败。为了安全，混合模型保持关闭。' -ForegroundColor Red
    Write-Host $_.Exception.Message
    if (Test-Path -LiteralPath $logPath) { Write-Host ('详细记录：' + $logPath) }
    exit 3
}
