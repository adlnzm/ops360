# Architecture
SQL Server is the system of record and the **only** place SLA logic lives. Power Apps/Automate call stored procedures; Power BI reads `rpt.*` views.

| Schema | Responsibility |
|---|---|
| `ops` | Teams, employees, case assignments, escalations |
| `crm` | Customers, cases, statuses/transitions, case status history |
| `comm` | Channels, types, communications, qualification records |
| `sla` | Calendars, hours, holidays, policies, CaseSLAs, policy history, pauses, breaches, business-time functions |
| `inc` | Incidents, root causes, contributing factors, investigations, corrective/preventive actions |
| `logi` | Merchants, orders, deliveries, driver assignments, delivery events |
| `audit` | `CaseEvents` operational/audit trail |
| `rpt` | Reporting views |
| `test` | Test helpers and results (development only) |

## Time convention
All timestamps are **UTC `datetime2(0)`** (whole seconds). Calendars store a fixed `UtcOffsetMinutes` (Qatar +180, no DST) and **local** working hours/holidays.
Procedures take an optional `@AsOfUtc` ("now"), which may not be in the future; production callers pass NULL.

## Engine flow
create case → `sla.usp_AssignInitialCaseSLA` (policy match, deadlines, history row, picks up an earlier qualifying response, records already-missed deadlines) →
communications qualify and stop the first-response clock → pauses (request → approve/reject → resume) extend deadlines by merged, business-time pause seconds →
`sla.usp_EvaluateCaseSLABreaches` records breaches (BreachedAt = DueAt) → resolve/cancel finalise the clocks.
Every procedure owns its transaction only when none is open; otherwise it uses a savepoint. Validation errors use documented `THROW` numbers.
