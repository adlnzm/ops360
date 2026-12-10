<#
.SYNOPSIS  Deploys ServiceOps360 using sqlcmd. Never drops anything.
.EXAMPLE   .\scripts\Deploy-Database.ps1 -Server "endelap\SQLEXPRESS" -Database ServiceOps360 -DryRun
.EXAMPLE   .\scripts\Deploy-Database.ps1 -Server "endelap\SQLEXPRESS" -Database ServiceOps360 -IncludeTestSupport -IncludeDemoData
Notes
  * Objects are CREATE OR ALTER / IF NOT EXISTS, so re-running on an existing database only (re)applies definitions (views, procedures, functions).
  * 900_sample_*  : tiny fixture rows the automated tests need (customers CUST-0001/2, merchants MER-0001/2). Opt in with -IncludeSampleData.
  * 900_demo_*    : the large demonstration dataset. Opt in with -IncludeDemoData. It always runs LAST and is idempotent.
  * 00_create_database.sql targets the database name ServiceOps360_Rebuild; it is skipped when -Database is any other name.
NOT EXECUTED by the author. Use -DryRun first.
#>
param(
  [string]$Server = ".\SQLEXPRESS",
  [string]$Database = "ServiceOps360_Rebuild",
  [switch]$IncludeSampleData,
  [switch]$IncludeTestSupport,
  [switch]$IncludeDemoData,
  [switch]$DryRun
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$files = @()
if ($Database -eq "ServiceOps360_Rebuild") { $files += "database\00_create_database.sql" }
$ordered = @("database\schemas","database\tables","database\functions","database\procedures","database\views","database\seed_data")
$demo = @()
foreach ($d in $ordered) {
  Get-ChildItem (Join-Path $root $d) -Filter *.sql | Sort-Object Name | ForEach-Object {
    if ($d -eq "database\seed_data" -and $_.Name -like "900_sample*" -and -not $IncludeSampleData) { return }
    if ($d -eq "database\seed_data" -and $_.Name -like "900_demo*") { if ($IncludeDemoData) { $demo += (Join-Path $d $_.Name) }; return }
    $files += (Join-Path $d $_.Name)
  }
}
if ($IncludeTestSupport) { $files += "tests\helpers\000_test_support.sql" }
$files += $demo
foreach ($f in $files) {
  Write-Host "==> $f"
  if ($DryRun) { continue }
  $target = if ($f -like "*00_create_database.sql") { "master" } else { $Database }
  # -b: stop on error; -I: QUOTED_IDENTIFIER ON (required for filtered indexes)
  sqlcmd -S $Server -d $target -E -b -I -i (Join-Path $root $f)
  if ($LASTEXITCODE -ne 0) { throw "Deployment failed at $f (sqlcmd exit $LASTEXITCODE)" }
}
Write-Host "Deployment finished. Next: scripts\Run-Tests.ps1, then (if demo data loaded) scripts\Validate-DemoData.sql"
