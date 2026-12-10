# Power BI semantic model (design only - no .pbix was built)
Mode: **Import** from SQL Server views in schema `rpt`. All SLA outcomes are decided in the database; DAX counts them (power_bi/dax/measures.dax).

## Tables
| Power BI table | Source view | Grain |
|---|---|---|
| FactCaseSLA | rpt.vw_CaseSLADetail | 1 row per case (appended: date keys, current assignee/team, IsOpenCase, IsUnassigned, open-breach flags) |
| FactDelivery | rpt.vw_FactDelivery | 1 row per delivery |
| FactIncident | rpt.vw_FactIncident | 1 row per incident (cases/factors/actions pre-aggregated: no fan-out) |
| FactAction | rpt.vw_FactAction | 1 row per incident action |
| BridgeIncidentFactor | rpt.vw_BridgeIncidentFactor | incident x contributing factor |
| FactBacklogDaily | rpt.vw_BacklogDaily | local day x priority (open backlog at end of day) |
| DimDate | rpt.vw_DimDate | 1 row per Qatar-local day 2025-2028 (working-day and holiday flags) |
| Aggregates (optional) | vw_SLAComplianceByPriority, vw_DeliveryPerformanceByMerchant, vw_RootCauseSummary, vw_RecurringIncidents, vw_ActionStatus, vw_OpenWorkloadByEmployee | pre-aggregated; use for reconciliation |

## DimDate decision
**Create it in SQL Server (done: `rpt.vw_DimDate`)** - the working-day/holiday logic already lives in `sla.BusinessCalendar*`, so Power BI and the SLA engine agree on what a working day is. Keys are Qatar-local `yyyymmdd`, produced by `rpt.fn_LocalDateKey`.
Several facts have more than one date, so relate each fact date key to `DimDate[DateKey]` with ONE active relationship and the rest INACTIVE; activate with `USERELATIONSHIP` inside measures:
| Fact | Active | Inactive (use USERELATIONSHIP) |
|---|---|---|
| FactCaseSLA | CreatedDateKey | ResolvedDateKey, ClosedDateKey |
| FactDelivery | PromisedDateKey | OrderedDateKey, DeliveredDateKey |
| FactIncident | OccurredDateKey | ClosedDateKey |
| FactAction | DueDateKey | CompletedDateKey |
| FactBacklogDaily | DateKey | - |
Other relationships (single direction, one-to-many): FactDelivery[MerchantCode] and FactIncident[MerchantCode] to a merchant dimension, FactCaseSLA[CurrentAssigneeEmployeeId] / FactAction[OwnerEmployeeId] to an employee dimension, BridgeIncidentFactor[IncidentId] to FactIncident[IncidentId] (many-to-one). Build the merchant/employee dimensions from `logi.Merchants` / `ops.Employees` (add small `rpt` views when the model is built).

## Backlog trends (no fabricated history)
`rpt.vw_CaseStatusInterval` turns the real, timestamped `crm.CaseStatusHistory` rows into validity intervals (LEAD), and `rpt.vw_BacklogDaily` counts cases whose status at the END of each Qatar-local day was a backlog status.
Status is the only attribute that can be reconstructed this way. If the business needs "SLA state as of a past date" or "assignee as of a past date", add a nightly snapshot table (`rpt.CaseSnapshotDaily`) written by a scheduled procedure; do NOT back-fill it from current-state data.

## Dashboards -> sources
1 Executive Operations Overview: FactCaseSLA, FactBacklogDaily. 2 SLA Performance & Monitoring: FactCaseSLA (+ vw_SLAComplianceByPriority for reconciliation). 3 Incident & Root-Cause Intelligence: FactIncident, FactAction, BridgeIncidentFactor, vw_RootCauseSummary. 4 Workforce & Service Operations: FactCaseSLA (assignee/team), vw_OpenWorkloadByEmployee - workload COUNTS only, not productivity scores. 5 Logistics & Delivery Intelligence: FactDelivery, vw_DeliveryPerformanceByMerchant.
