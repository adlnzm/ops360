# Business rules as implemented
**Calendar**: Sun–Thu 07:00–20:00 local (UTC+3). Fri/Sat have no hours rows. Holidays are rows in `sla.BusinessCalendarHolidays` (local date). Seed holidays are samples.
**Deadlines**: `Add(start, targetMinutes*60 + approvedPausedBusinessSeconds)` in business time from `SLAStartAt` (= case creation). A start outside hours begins at the next opening; a deadline that lands exactly on closing time stays at closing.
**Breach**: a PENDING, un-paused clock whose due time is strictly before the evaluation instant. Responding/resolving exactly at the due time meets the SLA.

**Q. First-response qualification** (`comm.usp_QualifyCommunication`), first match wins:
INBOUND → no · automated → no · type cannot qualify (auto-ack, customer message, internal note) → no · no employee → no ·
voice channel not ANSWERED → no · non-voice body under 10 characters → no · otherwise qualifies. Earliest qualifying response is retained; an earlier backfill corrects it.

**Pauses**: scope RESOLUTION (default), FIRST_RESPONSE or BOTH. Only APPROVED pauses count. Overlaps are merged before counting. Open pauses are capped at the as-of instant.
A clock can be paused only while PENDING. Approval first records any breach that happened before the pause start and refuses if the clock had already breached.
Resuming a pause for an already-completed clock closes the pause record but never recalculates the stored deadline or outcome.

**Policy change**: reasons/validity rules in `docs/ERROR_CODES.md` (502xx). Breaches before the effective time are recorded against the old history row; pending deadlines are recomputed from SLA start with the new targets plus pause time.

**Lifecycle**: NEW→OPEN/IN_PROGRESS/CANCELLED; … RESOLVED→CLOSED or REOPENED; CLOSED and CANCELLED are terminal (transition table in seed data). Resolution needs a summary; cancellation needs a reason.
The first resolution outcome is retained; reopening and re-resolving does not re-evaluate it. Cancelling marks PENDING clocks NOT_APPLICABLE; a clock already BREACHED stays BREACHED with its breach closed as CLOSED_ON_CANCELLATION.

## KPI definitions (reporting layer, 0.2.0)
Outcome vocabulary (set by the SLA engine, never re-derived in reporting): `MET` on time - `MET_LATE` completed after the deadline - `BREACHED` deadline passed and not completed (also a case cancelled after a breach) - `PENDING` - `NOT_APPLICABLE`.
Compliance denominator ("Measured") = `MET + MET_LATE + BREACHED`. `PENDING` and `NOT_APPLICABLE` are excluded.

| KPI | Numerator | Denominator | Notes |
|---|---|---|---|
| Resolution Late Count | cases with `ResolutionStatus = MET_LATE` | - | never includes BREACHED |
| Resolution Breached Count | cases with `ResolutionStatus = BREACHED` | - | split into Open (breach row `OPEN`) and Historical (breached, then cancelled) |
| Resolution Compliance % | `MET` | Measured | |
| Resolution SLA Miss Rate % | `MET_LATE + BREACHED` | Measured | = 100 - Compliance %. This replaces the old measure named "Breach Rate %", which was a miss rate, not a breach rate |
| Resolution Breach Rate % | `BREACHED` | Measured | true breach rate |
| First-response Late / Breached / Compliance % / Miss Rate % | same definitions on `FirstResponseStatus` | Measured | |
| Delivery Success Rate % (existing) | `DELIVERED` | Eligible completed | outcome only |
| **On-Time Delivery Rate %** | `DELIVERED` and `DeliveredAt <= PromisedAt` | Eligible completed | a late delivery is in the denominator, not the numerator |
| Eligible completed deliveries | statuses `DELIVERED`, `FAILED`, `RETURNED` | - | same population as Success Rate, so both KPIs are comparable; in-flight (`PENDING/ASSIGNED/OUT_FOR_DELIVERY`) excluded |
All ratios use `NULLIF(denominator, 0)` (SQL) or `DIVIDE` (DAX).
**Decision to confirm:** `FAILED` is not a terminal state in the delivery state machine (a retry is possible), so a currently-FAILED delivery counts as "completed unsuccessfully" until retried. If the business prefers to count only `DELIVERED` and `RETURNED` as completed, change one predicate in `vw_DeliveryPerformanceByMerchant`, `vw_FactDelivery` (`IsEligibleCompleted`) and the DAX denominator.
