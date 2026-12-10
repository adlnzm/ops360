<#
.SYNOPSIS  Runs every generated test group and writes raw sqlcmd output to docs\evidence\<group>.txt
           The tests are rollback-only. They write one summary row per scenario to test.RunResults.
#>
param([string]$Server = ".\SQLEXPRESS", [string]$Database = "ServiceOps360_Rebuild")
$ErrorActionPreference = "Continue"
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root "docs\evidence"; New-Item -ItemType Directory -Force $out | Out-Null
$failed = @()
Get-ChildItem (Join-Path $root "tests") -Recurse -Filter *.sql | Where-Object { $_.FullName -notlike "*\helpers\*" } | Sort-Object FullName | ForEach-Object {
  Write-Host "Running $($_.Name)"
  sqlcmd -S $Server -d $Database -E -C -b -I -W -s "|" -i $_.FullName -o (Join-Path $out ($_.BaseName + ".txt"))
  if ($LASTEXITCODE -ne 0) { $failed += $_.Name }
}
sqlcmd -S $Server -d $Database -E -C -I -W -s "|" -Q "SELECT * FROM test.vw_GroupSummary ORDER BY GroupCode" -o (Join-Path $out "_summary.txt")
Get-Content (Join-Path $out "_summary.txt")
if ($failed.Count -gt 0) { Write-Host "FAILED groups: $($failed -join ', ')" -ForegroundColor Red; exit 1 } else { Write-Host "All groups returned success." -ForegroundColor Green }
