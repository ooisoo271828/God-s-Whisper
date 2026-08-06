param(
    [switch]$SkipCalculate
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$model = Join-Path $root 'economy_model/model/calculate.py'
$output = Join-Path $root 'economy_model/output'

if (-not $SkipCalculate) {
    python $model
    if ($LASTEXITCODE -ne 0) {
        throw "2F 数值模型退出码不为 0: $LASTEXITCODE"
    }
}

function Assert-Condition([bool]$condition, [string]$message) {
    if (-not $condition) { throw "2F 验收失败: $message" }
}

$checks = @(Import-Csv (Join-Path $output 'cultivation_supply_checks.csv'))
$books = @(Import-Csv (Join-Path $output 'cultivation_book_supply.csv'))
$paths = @(Import-Csv (Join-Path $output 'cultivation_path_lock_fit.csv'))
$growth = @(Import-Csv (Join-Path $output 'growth_table.csv'))
$failed = @($checks | Where-Object { $_.status -ne 'PASS' })

Assert-Condition ($checks.Count -gt 0) '自动验算没有输出'
Assert-Condition ($failed.Count -eq 0) ("存在 FAIL: " + (($failed | ForEach-Object { $_.check_id }) -join ', '))
Assert-Condition ($books.Count -eq 6) ("功法书投放行数应为 6，实际 $($books.Count)")
Assert-Condition ($paths.Count -eq 12) ("阶段池卡点明细应为 12，实际 $($paths.Count)")
Assert-Condition ($growth.Count -eq 3) ("120 年成长锚点应有 3 档，实际 $($growth.Count)")
Assert-Condition (@($books | Where-Object { $_.stage_id -eq 'to_qi' -and $_.book_type_count -eq '40' }).Count -eq 1) '升练气应使用 40 本胎息当前阶段书'
Assert-Condition (@($books | Where-Object { $_.stage_id -eq 'to_foundation' -and $_.book_type_count -eq '28' }).Count -eq 1) '升筑基应使用 28 本正式过渡池书'
Assert-Condition (@($books | Where-Object { $_.stage_id -eq 'to_zifu' -and $_.book_type_count -eq '16' }).Count -eq 1) '升紫府应使用 16 本正式过渡池书'
Assert-Condition (@($paths | Where-Object { $_.status -ne 'PASS' }).Count -eq 0) '存在超出阶段预算的道途阶段池'
Assert-Condition (@($growth | Where-Object { $_.book_gate_status -ne 'PASS' }).Count -eq 0) '120 年成长锚点存在功法门槛卡点'

$maxProbability = ($checks | Where-Object { $_.check_id -eq 'max_drop_probability' }).actual
$passCount = @($checks | Where-Object { $_.status -eq 'PASS' }).Count
Write-Output ("PASS: Batch 2F long-horizon cultivation fit. checks=$passCount/$($checks.Count); books=$($books.Count); pathPools=$($paths.Count); maxDrop=$maxProbability")
