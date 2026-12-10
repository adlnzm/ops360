# Power Platform — SPECIFICATION ONLY (nothing built)
**Licensing/availability check first**: the SQL Server connector is Premium, and a local SQL Server Express needs an on-premises data gateway. This conflicts with "avoid paid dependencies" — confirm before Phase 8.
## Flows (Power Automate) → procedure called
| Flow | Trigger | Calls |
|---|---|---|
| New case / assignment notification | Row created in `ops.CaseAssignments` or `crm.ServiceCases` | read-only |
| SLA risk alert | Recurrence 15 min | query cases with pending clocks nearing due (add an `rpt` at-risk view; not yet written) |
| SLA breach notification | Recurrence 5 min | `EXEC sla.usp_EvaluateCaseSLABreaches` then read new `sla.CaseSLABreaches` |
| Pause approval | Approval action | `sla.usp_ApproveCaseSLAPause` / `usp_RejectCaseSLAPause` |
| Resumption notice | After `usp_ResumeCaseSLAPause` | read outputs |
| Corrective action reminder | Daily | `rpt.vw_ActionStatus` overdue |
## Apps (Power Apps): screens for case create/manage (`crm.usp_CreateServiceCase`, `usp_TransitionCaseStatus`), communications (`comm.usp_RecordCommunication`), assignment (`ops.usp_AssignCase`), pauses (request/approve/reject/resume), investigations (`inc.usp_*`), delivery incidents (`logi.usp_RecordDeliveryEvent`).
Apps pass `@AsOfUtc = NULL`. Surface SQL error numbers from docs/ERROR_CODES.md as user messages. Power Pages: out of scope until licensing is confirmed.
