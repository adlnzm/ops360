# Procedure catalogue (all take optional @AsOfUtc / @AtUtc; NULL = now)
| Procedure | Purpose |
|---|---|
| `crm.usp_CreateServiceCase` | Create case (+ SLA unless @AssignSla=0) |
| `crm.usp_TransitionCaseStatus` | Validated status change; resolves/cancels the SLA |
| `sla.usp_AssignInitialCaseSLA` | Initial SLA, history row, immediate breach handling |
| `sla.usp_ChangeCaseSLAPolicy` | Replace policy with history |
| `sla.usp_RequestCaseSLAPause` / `usp_ApproveCaseSLAPause` / `usp_RejectCaseSLAPause` / `usp_ResumeCaseSLAPause` | Pause lifecycle |
| `sla.usp_RecordCaseFirstResponse` | Apply a qualifying communication |
| `sla.usp_RecalculateCaseSLADeadlines` / `usp_EvaluateCaseSLABreaches` | Internal engine steps (breach evaluation can be scheduled for all cases) |
| `sla.usp_CompleteCaseResolution` / `usp_CancelCaseSLA` | Called by status transitions |
| `comm.usp_RecordCommunication` / `usp_QualifyCommunication` | Communications |
| `ops.usp_AssignCase` / `usp_EscalateCase` | Assignment, reassignment, escalation |
| `inc.usp_*` | Incident, link case, investigation, root cause, factor, actions, close |
| `logi.usp_CreateDelivery` / `usp_AssignDriver` / `usp_RecordDeliveryEvent` | Delivery state machine |
Functions: `sla.fn_NowUtc`, `fn_BusinessSecondsBetween`, `fn_AddBusinessSeconds`, `fn_PausedBusinessSeconds`.

## Reporting objects added in 0.2.0 (schema `rpt`)
`fn_LocalDateKey` (UTC -> Qatar-local yyyymmdd) - `vw_DimDate` - `vw_FactDelivery` - `vw_FactIncident` - `vw_FactAction` - `vw_BridgeIncidentFactor` - `vw_CaseStatusInterval` - `vw_BacklogDaily`.
Additive columns (existing columns and their order unchanged) on `vw_CaseSLADetail`, `vw_SLAComplianceByPriority`, `vw_DeliveryPerformanceByMerchant`.
