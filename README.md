# ServiceOps360 (clean-room rebuild) - 0.2.0 Enhanced Demo

![ServiceOps360 Operational Intelligence Dashboard](images/cover.png)
Service-operations platform: customer cases, SLA engine on a Qatar business calendar, communications, incidents / root cause,
workforce assignment, merchant and delivery operations, reporting views, Power BI and Power Platform specifications.

## Read this first: what this package is, and is not
| Item | State |
|---|---|
| SQL Server schema, functions, procedures, views, seed data | **Written. Never compiled or executed** (no SQL Server was available to the author). |
| 124 automated test scenarios (T-SQL, rollback-only) | **Written. Never run.** Status in `docs/VALIDATION_MASTER.md` is NOT EXECUTED. |
| Expected values in tests | Cross-checked with an independent Python model (`tools/reference_model.py`). |
| Power BI | Semantic-model design, DAX and Power Query **text**. No `.pbix` was built. |
| Power Apps / Power Automate / Power Pages | **Specifications only.** Nothing was built in Power Platform. |
| Your existing ServiceOps360 database | **Not inspected, not touched.** This is a separate build into `ServiceOps360_Rebuild`. |

Expect a first deployment to surface syntax or logic errors. Paste the exact SQL Server messages back and they get fixed; the
brief's rule stands: nothing is "verified" until the evidence exists.

## Quick start (Windows, SQL Server Express, sqlcmd installed)
```powershell
.\scripts\Deploy-Database.ps1 -Server ".\SQLEXPRESS" -DryRun                     # list files first
.\scripts\Deploy-Database.ps1 -Server ".\SQLEXPRESS" -IncludeSampleData -IncludeTestSupport
.\scripts\Run-Tests.ps1       -Server ".\SQLEXPRESS"                              # raw output -> docs\evidence\
```
Minimum SQL Server 2016 SP1. Check `SELECT @@VERSION` and compatibility level first.

## Layout
`database/` DDL, functions, procedures, views, seed · `tests/` generated T-SQL tests (`tools/generate_tests*.py` regenerate them) ·
`docs/` architecture, rules, error codes, validation · `power_bi/`, `power_platform/` design artefacts · `scripts/` deploy, test runner, Stage-A discovery.

## Design decisions you should confirm
See `docs/ASSUMPTIONS_AND_OPEN_QUESTIONS.md`. Several are business rules I had to choose (e.g. what counts as a "meaningful" response, how reopening affects the SLA).

## 0.2.0: demonstration data and analytical reporting layer
| Item | State |
|---|---|
| `900_demo_operational_data.sql` (300 cases, 180 orders/deliveries, 40 incidents, ...) | **Generated and statically self-checked in Python; NOT executed** (no SQL Server available to the author) |
| `scripts/Validate-DemoData.sql` (read-only, ~120 checks incl. per-case comparison with an independent simulation) | **NOT executed** |
| New views, KPI columns, test group RF (13 scenarios) | **NOT executed** |
| Original 13 test files | Byte-identical to 0.1.0 (owner reported 124/124 pass on 0.1.0) |
Run order: `Deploy-Database.ps1 ... -IncludeDemoData` -> `Run-Tests.ps1` -> `Validate-DemoData.sql`. Evidence write-up and expected counts: `docs/evidence/demo_data_validation.md`.
Regenerate: `python tools/demo_emit.py && python tools/demo_validate_emit.py && python tools/generate_tests.py && python tools/generate_tests_modules.py && python tools/gen_validation_master.py`.
