# VALIDATION MASTER

**How to read the Status column**
- `OWNER-REPORTED PASS` - the project owner reported that the first 13 groups (124 scenarios) ran with 0 failures against their database. The author of this file did not see the raw output, so it is recorded as reported, not independently verified. Keep the raw `docs/evidence/*.txt` files from `scripts/Run-Tests.ps1` as proof.
- `NOT EXECUTED` - written but never run (group RF, added with the demo-data release).
- Demo-data validation (`scripts/Validate-DemoData.sql`) is a separate suite: see `docs/evidence/demo_data_validation.md` - **NOT EXECUTED**.

A group is COMPLETE only when every scenario shows PASS in a run whose raw output is retained.

Expected values were derived from the business rules and cross-checked with an independent Python model (`tools/reference_model.py`).

| Group | Formal validation | Scenarios | Status | Test script |
|---|---|---|---|---|
| V1 | Formal 1 - Policy rejection rules | 11 | OWNER-REPORTED PASS | `tests/database/policy/v1_policy_rejection.sql` |
| V2 | Formal 2 - First-response SLA | 14 | OWNER-REPORTED PASS | `tests/database/communications/v2_first_response.sql` |
| V3 | Formal 3 - Pause lifecycle | 18 | OWNER-REPORTED PASS | `tests/database/sla/v3_pause_lifecycle.sql` |
| V4 | Formal 4 - SLA lifecycle | 12 | OWNER-REPORTED PASS | `tests/database/sla/v4_sla_lifecycle.sql` |
| V5 | Formal 5 - Breach management | 9 | OWNER-REPORTED PASS | `tests/database/sla/v5_breach_management.sql` |
| V6 | Formal 6 - Policy-history integrity | 9 | OWNER-REPORTED PASS | `tests/database/policy/v6_policy_history_integrity.sql` |
| V0 | Initial assignment (supplementary) | 8 | OWNER-REPORTED PASS | `tests/database/sla/v0_initial_assignment.sql` |
| CL | Case lifecycle (Phase 2) | 8 | OWNER-REPORTED PASS | `tests/database/case_lifecycle/case_lifecycle.sql` |
| AS | Assignments (Phase 5) | 9 | OWNER-REPORTED PASS | `tests/database/assignments/assignments.sql` |
| IN | Incidents (Phase 4) | 10 | OWNER-REPORTED PASS | `tests/database/incidents/incidents.sql` |
| DL | Deliveries (Phase 6) | 10 | OWNER-REPORTED PASS | `tests/database/deliveries/deliveries.sql` |
| IT | Integration | 2 | OWNER-REPORTED PASS | `tests/integration/end_to_end.sql` |
| RP | Reporting reconciliation | 4 | OWNER-REPORTED PASS | `tests/reporting/reporting_reconciliation.sql` |
| RF | Reporting fact views & KPI definitions (NEW in 0.2.0) | 13 | NOT EXECUTED | `tests/reporting/reporting_fact_views.sql` |

Total scenarios documented: 137.

## V1 - Policy rejection rules
Script: `tests/database/policy/v1_policy_rejection.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| V1-01 | Inactive replacement policy rejected | `ERR 50205` | - | reported pass |
| V1-02 | Expired replacement policy rejected | `ERR 50206` | - | reported pass |
| V1-03 | Future-effective replacement policy rejected | `ERR 50206` | - | reported pass |
| V1-04 | Same-policy replacement rejected | `ERR 50203` | - | reported pass |
| V1-05 | Replacement policy on a different business calendar rejected | `ERR 50207` | - | reported pass |
| V1-06 | Effective time before SLA start rejected | `ERR 50208` | - | reported pass |
| V1-07 | Future effective time rejected | `ERR 50209` | - | reported pass |
| V1-08 | Effective time equal to current history start (invalid chronology) rejected | `ERR 50210` | - | reported pass |
| V1-09 | Blank change reason rejected | `ERR 50211` | - | reported pass |
| V1-10 | Change on a resolved case rejected | `ERR 50202` | - | reported pass |
| V1-11 | CONTROL: valid change succeeds and recalculates the pending deadline | `hist=2;prevTo=2026-03-01 10:00:00;cur=POL-HIGH-V1;resDue=2026-03-01 16:00:00;origResDue=2026-03-02 08:00:00` | - | reported pass |

## V2 - First-response SLA
Script: `tests/database/communications/v2_first_response.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| V2-01 | Meaningful employee email qualifies | `FR=MET;at=2026-03-01 08:30:00;reason=QUALIFIES` | - | reported pass |
| V2-02 | Automated acknowledgement does not qualify | `FR=PENDING;at=NULL;reason=AUTOMATED` | - | reported pass |
| V2-03 | Unanswered outbound call does not qualify | `FR=PENDING;at=NULL;reason=UNANSWERED_CALL` | - | reported pass |
| V2-04 | Inbound customer message does not qualify | `FR=PENDING;at=NULL;reason=INBOUND` | - | reported pass |
| V2-05 | Earliest qualifying response retained; later duplicates ignored; earlier backfill corrects | `FR=MET;at=2026-03-01 08:30:00;recorded=1;corrected=1` | - | reported pass |
| V2-06 | Duplicate communication (same external reference) creates no duplicate response event | `comms=1;events=1;dup=1` | - | reported pass |
| V2-07 | Qualifying response after the deadline: MET_LATE and breach closed | `FR=MET_LATE;at=2026-03-01 09:30:00;breaches=1;breachStatus=CLOSED_ON_COMPLETION` | - | reported pass |
| V2-08 | Response exactly at the deadline is MET (no breach) | `FR=MET;at=2026-03-01 09:00:00;breaches=0` | - | reported pass |
| V2-09 | Too-short message does not qualify | `FR=PENDING;at=NULL;reason=TOO_SHORT` | - | reported pass |
| V2-10 | Internal note does not qualify | `FR=PENDING;at=NULL;reason=INTERNAL_TYPE` | - | reported pass |
| V2-11 | Answered outbound call qualifies | `FR=MET;at=2026-03-01 08:15:00;reason=QUALIFIES` | - | reported pass |
| V2-12 | Response recorded before SLA assignment is picked up at assignment | `FR=MET;at=2026-03-01 08:20:00;breaches=0` | - | reported pass |
| V2-13 | Communication on a cancelled case rejected | `ERR 50412` | - | reported pass |
| V2-14 | Communication timestamp after the evaluation time rejected | `ERR 50413` | - | reported pass |

## V3 - Pause lifecycle
Script: `tests/database/sla/v3_pause_lifecycle.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| V3-01 | Pending pause excluded from elapsed time | `paused=0;due=2026-03-02 08:00:00` | - | reported pass |
| V3-02 | Rejected pause excluded from elapsed time | `paused=0;due=2026-03-02 08:00:00` | - | reported pass |
| V3-03 | Approved open pause capped at as-of; deadline extended | `paused=5400;flag=1;due=2026-03-02 09:30:00` | - | reported pass |
| V3-04 | Resumed pause uses actual duration; original deadline preserved | `paused=7200;flag=0;due=2026-03-02 10:00:00;orig=2026-03-02 08:00:00` | - | reported pass |
| V3-05 | Overlapping pauses are not double-counted | `paused=10800;due=2026-03-02 11:00:00` | - | reported pass |
| V3-06 | Pause across a Fri/Sat weekend counts only business time | `paused=10800;due=2026-03-08 11:00:00` | - | reported pass |
| V3-07 | Resuming a pending pause rejected | `ERR 50322` | - | reported pass |
| V3-08 | Duplicate resumption rejected | `ERR 50323` | - | reported pass |
| V3-09 | Resumption before pause start rejected | `ERR 50324` | - | reported pass |
| V3-10 | Resumption in the future rejected | `ERR 50325` | - | reported pass |
| V3-11 | Approving an already-approved pause rejected | `ERR 50312` | - | reported pass |
| V3-12 | Pause starting before SLA start rejected | `ERR 50304` | - | reported pass |
| V3-13 | Pause starting in the future rejected | `ERR 50305` | - | reported pass |
| V3-14 | Duplicate pause request rejected | `ERR 50307` | - | reported pass |
| V3-15 | Resuming a rejected pause rejected | `ERR 50322` | - | reported pass |
| V3-16 | Resume after the case was resolved: stored outcome/deadline NOT recalculated; pause record closed | `RES=MET;due=2026-03-02 09:00:00;pausedSec=3600;flag=0;resumedAt=2026-03-01 12:00:00` | - | reported pass |
| V3-17 | Approval refused when the clock had already breached before the pause start | `ERR 50313` | - | reported pass |
| V3-18 | Approval/rejection attribution and timestamps recorded | `status=APPROVED;by=EMP-0003;at=2026-03-01 11:00:00;reqBy=EMP-0001` | - | reported pass |

## V4 - SLA lifecycle
Script: `tests/database/sla/v4_sla_lifecycle.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| V4-01 | Resolution before deadline: MET; first response untouched; deadline unchanged | `FR=MET;RES=MET;completed=2026-03-01 11:00:00;due=2026-03-02 08:00:00;breaches=0;case=RESOLVED` | - | reported pass |
| V4-02 | Late resolution: MET_LATE; breach recorded at due time and closed on completion | `RES=MET_LATE;completed=2026-03-02 10:00:00;breaches=1;breachStatus=CLOSED_ON_COMPLETION;breachAt=2026-03-02 08:00:00` | - | reported pass |
| V4-03 | Closure after resolution leaves the SLA outcome unchanged | `case=CLOSED;RES=MET;closedAt=2026-03-01 12:00:00` | - | reported pass |
| V4-04 | Cancellation: pending clocks become NOT_APPLICABLE | `FR=NOT_APPLICABLE;RES=NOT_APPLICABLE;breaches=0` | - | reported pass |
| V4-05 | Reopen then resolve again: first resolution outcome retained | `case=RESOLVED;reopen=1;RES=MET;completed=2026-03-01 11:00:00` | - | reported pass |
| V4-06 | Pause request after resolution rejected (no inappropriate recalculation) | `ERR 50306` | - | reported pass |
| V4-07 | Closed case cannot be reopened | `ERR 50511` | - | reported pass |
| V4-08 | NEW cannot jump straight to RESOLVED | `ERR 50511` | - | reported pass |
| V4-09 | Resolution without a summary rejected | `ERR 50512` | - | reported pass |
| V4-10 | Cancellation without a reason rejected | `ERR 50513` | - | reported pass |
| V4-11 | Breached then cancelled: clock stays BREACHED, breach closed on cancellation | `FR=BREACHED;RES=NOT_APPLICABLE;breachStatus=CLOSED_ON_CANCELLATION` | - | reported pass |
| V4-12 | Status history records every transition | `history=4` | - | reported pass |

## V5 - Breach management
Script: `tests/database/sla/v5_breach_management.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| V5-01 | First-response breach recorded at due time | `FR=BREACHED;RES=PENDING;breaches=1;at=2026-03-01 09:00:00;status=OPEN` | - | reported pass |
| V5-02 | Resolution breach recorded with correct type and time | `RES=BREACHED;breaches=1;type=RESOLUTION;at=2026-03-02 08:00:00` | - | reported pass |
| V5-03 | Repeated evaluation creates no duplicate breach | `breaches=1` | - | reported pass |
| V5-04 | Evaluating exactly at the deadline is not a breach | `FR=PENDING;breaches=0` | - | reported pass |
| V5-05 | Late SLA assignment: both deadlines already passed are recorded immediately | `FR=BREACHED;RES=BREACHED;breaches=2;frAt=2026-03-01 09:00:00;resAt=2026-03-02 08:00:00` | - | reported pass |
| V5-06 | Breach references the policy-history row in force | `match=1` | - | reported pass |
| V5-07 | Clock under an open approved pause is not breached | `RES=PENDING;flag=1;breaches=0` | - | reported pass |
| V5-08 | Database blocks a duplicate breach row even if inserted manually | `ERR 2627` | - | reported pass |
| V5-09 | Evaluating all cases (NULL id) is safe and does not error | `ok` | - | reported pass |

## V6 - Policy-history integrity
Script: `tests/database/policy/v6_policy_history_integrity.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| V6-01 | Initial snapshot | `rows=1;from=2026-03-01 08:00:00;to=NULL;prev=NULL;fr=60;res=780;frDue=2026-03-01 09:00:00;resDue=2026-03-02 08:00:00;cur=1` | - | reported pass |
| V6-02 | After a change: previous/replacement links and effective timestamps | `rows=2;row1To=2026-03-01 10:00:00;row2From=2026-03-01 10:00:00;row2Prev=row1;cur=row2` | - | reported pass |
| V6-03 | Two sequential changes stay chronological with exactly one open row | `rows=3;openRows=1;gaps=0` | - | reported pass |
| V6-04 | Out-of-order (earlier) change rejected after a later one | `ERR 50210` | - | reported pass |
| V6-05 | Breach attribution: first-response breach before change -> old row; resolution breach after change -> new row | `frBreachHist=row1;resBreachHist=row2` | - | reported pass |
| V6-06 | A breach that occurred before the change time is recorded by the change against the OLD row | `frBreachHist=row1` | - | reported pass |
| V6-07 | Historical deadline interpretation: snapshots keep the deadline at the time; Original* never changes | `row1ResDue=2026-03-02 08:00:00;row2ResDue=2026-03-01 16:00:00;origResDue=2026-03-02 08:00:00;curResDue=2026-03-01 16:00:00` | - | reported pass |
| V6-08 | Calendar consistency across history rows | `mismatch=0` | - | reported pass |
| V6-09 | Database blocks a second open history row | `ERR 2601` | - | reported pass |

## V0 - Initial assignment (supplementary)
Script: `tests/database/sla/v0_initial_assignment.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| V0-01 | Initial assignment: SLAStart = creation time; deadlines on business calendar; 1 history row | `start=2026-03-01 08:00:00;frDue=2026-03-01 09:00:00;resDue=2026-03-02 08:00:00;hist=1` | - | reported pass |
| V0-02 | Terminal (cancelled) case rejected | `ERR 50102` | - | reported pass |
| V0-03 | Duplicate SLA assignment rejected | `ERR 50103` | - | reported pass |
| V0-04 | No matching (inactive) policy rejected | `ERR 50104` | - | reported pass |
| V0-05 | Ambiguous policy match rejected | `ERR 50105` | - | reported pass |
| V0-06 | Case created on a non-working day: deadlines start at next opening | `frDue=2026-03-08 05:00:00;resDue=2026-03-08 17:00:00` | - | reported pass |
| V0-07 | Configured holiday (Mon 2026-03-02) is skipped | `resDue=2026-03-03 08:00:00` | - | reported pass |
| V0-08 | Case creation time in the future rejected | `ERR 50505` | - | reported pass |

## CL - Case lifecycle (Phase 2)
Script: `tests/database/case_lifecycle/case_lifecycle.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| CL-01 | Unknown category rejected | `ERR 50502` | - | reported pass |
| CL-02 | Blank subject rejected | `ERR 50504` | - | reported pass |
| CL-03 | Unknown customer rejected | `ERR 50501` | - | reported pass |
| CL-04 | Order belonging to another customer rejected | `ERR 50506` | - | reported pass |
| CL-05 | New case starts in NEW with a formatted case number | `status=NEW;numFormat=1` | - | reported pass |
| CL-06 | Creation writes status history and an audit event | `history=1;events=1` | - | reported pass |
| CL-07 | Transition before case creation rejected | `ERR 50515` | - | reported pass |
| CL-08 | Unknown target status rejected | `ERR 50511` | - | reported pass |

## AS - Assignments (Phase 5)
Script: `tests/database/assignments/assignments.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| AS-01 | First assignment creates one current assignment | `current=1;total=1` | - | reported pass |
| AS-02 | Reassignment closes the previous assignment and keeps history | `current=1;total=2;firstClosed=1` | - | reported pass |
| AS-03 | Assigning to the current assignee rejected | `ERR 50604` | - | reported pass |
| AS-04 | Assigning a resolved case rejected | `ERR 50602` | - | reported pass |
| AS-05 | Escalation target must be team lead/manager | `ERR 50611` | - | reported pass |
| AS-06 | Escalation reassigns to the lead and records the escalation | `escalations=1;currentIsLead=1` | - | reported pass |
| AS-07 | A driver cannot be assigned a customer case | `ERR 50603` | - | reported pass |
| AS-08 | Assignment before the previous one rejected | `ERR 50605` | - | reported pass |
| AS-09 | Workload view reconciles to base tables | `diff=0` | - | reported pass |

## IN - Incidents (Phase 4)
Script: `tests/database/incidents/incidents.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| IN-01 | One incident affecting two cases | `links=2` | - | reported pass |
| IN-02 | Root cause refused without a completed investigation | `ERR 50743` | - | reported pass |
| IN-03 | Closure refused without a primary root cause | `ERR 50783` | - | reported pass |
| IN-04 | Full lifecycle: investigate, root cause, factor, corrective action, close | `status=CLOSED;rc=RC-DRIVER-DELAY;factors=1;actions=1` | - | reported pass |
| IN-05 | Open action blocks closure | `ERR 50785` | - | reported pass |
| IN-06 | Duplicate contributing factor rejected | `ERR 50752` | - | reported pass |
| IN-07 | Linking the same case twice rejected | `ERR 50713` | - | reported pass |
| IN-08 | Reported time before occurrence rejected | `ERR 50703` | - | reported pass |
| IN-09 | Closure needs a corrective (not only preventive) action | `ERR 50784` | - | reported pass |
| IN-10 | Recurring incidents (same root cause + merchant) surface in the recurrence view | `recurring=1` | - | reported pass |

## DL - Deliveries (Phase 6)
Script: `tests/database/deliveries/deliveries.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| DL-01 | Happy path: assign, out for delivery, delivered | `status=DELIVERED;attempts=1;order=DELIVERED;events=3` | - | reported pass |
| DL-02 | Delivering without going out for delivery rejected | `ERR 50822` | - | reported pass |
| DL-03 | Failure without a reason rejected | `ERR 50823` | - | reported pass |
| DL-04 | Failed attempt then successful retry counts two attempts | `status=DELIVERED;attempts=2;order=DELIVERED;events=5` | - | reported pass |
| DL-05 | Non-driver cannot be assigned to a delivery | `ERR 50812` | - | reported pass |
| DL-06 | Event earlier than the previous event rejected | `ERR 50824` | - | reported pass |
| DL-07 | Second delivery for the same order rejected | `ERR 50802` | - | reported pass |
| DL-08 | Delivery after FAILED without retry rejected | `ERR 50822` | - | reported pass |
| DL-09 | Assignment of a finished delivery rejected | `ERR 50813` | - | reported pass |
| DL-10 | Merchant performance view reconciles (late delivery counted) | `diff=0;late>=1` | - | reported pass |

## IT - Integration
Script: `tests/integration/end_to_end.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| IT-01 | End-to-end journey: delivery problem -> case -> SLA -> assignment -> communication -> pause/resume -> incident -> root cause -> action -> resolve/close | `case=CLOSED;FR=MET;RES=MET;resDue=2026-03-02 10:00:00;pausedSec=7200;incident=CLOSED;linkedCases=1;delivery=DELIVERED;audit=1` | - | reported pass |
| IT-02 | A rejected operation leaves SLA state and audit trail unchanged (failure atomicity for validation failures) | `err=50205;hist=1;changeEvents=0` | - | reported pass |

## RP - Reporting reconciliation
Script: `tests/reporting/reporting_reconciliation.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| RP-01 | Compliance view first-response counts reconcile to base tables (MEDIUM) | `diff=0` | - | reported pass |
| RP-02 | Detail view has exactly one row per case (no join fan-out) | `diff=0` | - | reported pass |
| RP-03 | Business-time durations in the detail view are exact | `frBizSec=1200;resBizSec=10800` | - | reported pass |
| RP-04 | Resolution business seconds exclude approved pause time | `resBizSec=7200` | - | reported pass |

## RF - Reporting fact views & KPI definitions (NEW in 0.2.0)
Script: `tests/reporting/reporting_fact_views.sql` (rollback-only; each scenario in its own transaction).

| Scenario | Description | Expected | Actual | Result |
|---|---|---|---|---|
| RF-01 | Delivered late: success flag set, on-time flag NOT set, lateness measured | `delivered=1;onTime=0;late=1;lateMin=60.0;attempts=1` | - | NOT RUN |
| RF-02 | Delivered exactly at the promised time counts as on time | `delivered=1;onTime=1;late=0;lateMin=NULL` | - | NOT RUN |
| RF-03 | Failed delivery is an eligible completed outcome but never on time | `eligible=1;delivered=0;onTime=0;failed=1;failedAttempts=1` | - | NOT RUN |
| RF-04 | In-flight delivery is excluded from the on-time denominator | `eligible=0;onTime=0;status=OUT_FOR_DELIVERY` | - | NOT RUN |
| RF-05 | Merchant on-time KPI columns reconcile to base tables | `diffOnTime=0;diffElig=0` | - | NOT RUN |
| RF-06 | Action overdue only while open; completed-late action is not overdue | `a1Overdue=1;a1DaysPositive=1;a2Overdue=0;a2CompletedLate=1` | - | NOT RUN |
| RF-07 | Incident fact has no fan-out: 3 cases and 2 factors give 1 row with correct counts and 2 bridge rows | `rows=1;cases=3;factors=2;bridge=2` | - | NOT RUN |
| RF-08 | Investigation status: none started | `inv=NOT_STARTED;status=OPEN` | - | NOT RUN |
| RF-09 | Investigation status: started, then completed | `started=IN_PROGRESS;done=COMPLETED` | - | NOT RUN |
| RF-10 | Resolution KPI: late and breached stay distinct and reconcile (MEDIUM) | `diffLate=0;diffBreached=0;disjoint=0;diffOpen=0` | - | NOT RUN |
| RF-11 | Date dimension: weekend, working day, holiday flag, row count | `fri=0;sun=1;nationalDayHoliday=1;rows=1461` | - | NOT RUN |
| RF-12 | Backlog history is reconstructed from status history (open Mar 1-2, resolved Mar 3) | `d0301=1;d0302=1;d0303=0` | - | NOT RUN |
| RF-13 | Detail view exposes assignee and unassigned flag without fan-out | `before=1;after=0;assignee=EMP-0001;rows=1` | - | NOT RUN |

## Known limitations
- Single-session scripts: no concurrency (two simultaneous sessions) coverage - see docs/PRODUCTION_READINESS.md.
- Failure atomicity is tested for validation failures (IT-02), not for mid-procedure runtime faults.
- Expected values depend on the illustrative seed policies (15/240, 30/480, 60/780, 240/1560 minutes) and the Qatar calendar seed.
- RF-11 expects the sample holiday 2026-12-18 from seed_data/010; RF-13 expects employee EMP-0001; both are part of the reference seed.
