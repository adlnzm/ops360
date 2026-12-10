# Database design notes
- Keys/constraints: PKs on every table; FKs throughout; CHECKs on statuses and date logic (e.g. a clock has a met/completed timestamp **iff** its status is MET/MET_LATE).
- Filtered unique indexes: one current policy-history row per CaseSLA; one current assignment per case / per delivery; no duplicate non-rejected pause (CaseSLA, scope, start); one external reference per (case, channel).
- Unique `(CaseSLAId, BreachType)` prevents duplicate breaches at database level.
- `CaseSLAs.Original*DueAt` are never updated. `CaseSLAPolicyHistory` keeps target snapshots and the deadline snapshot at the time each row was created.
- Corrective and preventive actions share `inc.IncidentActions` (ActionType) instead of two near-identical tables (deliberate deviation from the brief's entity list).
- Breach statuses: OPEN, CLOSED_ON_COMPLETION, CLOSED_ON_CANCELLATION, VOIDED_BY_CORRECTION.
- Clock statuses: PENDING, MET, MET_LATE, BREACHED, NOT_APPLICABLE. `IsFirstResponsePaused` / `IsResolutionPaused` mark an open approved pause.
