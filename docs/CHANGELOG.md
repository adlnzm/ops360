# Changelog
## 0.2.0 - demo data and analytical layer (NOT EXECUTED by the author)
- Added `database/seed_data/900_demo_operational_data.sql` (generated, idempotent, single transaction; uses the existing procedures).
- Added `database/views/310_reporting_fact_views.sql`, `database/functions/110_rpt_functions.sql`; additive columns on three existing views.
- New KPIs: Resolution Late Count, Resolution Breached Count, On-Time Delivery Rate; "Breach Rate %" renamed "Resolution SLA Miss Rate %" (DAX).
- Added `scripts/Validate-DemoData.sql` (read-only), new test group RF (13 scenarios), generators in `tools/`.
- Deploy script: `-IncludeDemoData`, separate `900_sample*` / `900_demo*` handling. Original 13 test files are byte-identical to 0.1.0.
## 0.1.0
Initial clean-room build: schemas, tables, SLA engine, lifecycle/communication/incident/workforce/delivery procedures, reporting views, 124 generated test scenarios.
