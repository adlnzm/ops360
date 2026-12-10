# Assumptions and open questions (need your decision)
| # | Decision I made | Why it matters |
|---|---|---|
| A1 | SLA targets 15/240, 30/480, 60/780, 240/1560 minutes by priority | **Illustrative.** Replace with contractual values. |
| A2 | "Meaningful" message = at least 10 non-blank characters; answered call qualifies with no duration minimum | Defines first-response compliance. |
| A3 | Reopening does **not** restart or re-evaluate the resolution SLA | Alternative: new resolution cycle excluding the resolved interval. |
| A4 | Pause scope defaults to RESOLUTION; a pause is refused once its clock is met/breached | Brief says "applicable SLA clock". |
| A5 | Same person may request and approve a pause | Recommend separation of duties; not enforced because the brief did not require it. |
| A6 | Policy change keeps elapsed time and swaps in new targets from SLA start | Alternative: new target counted only from the effective time. |
| A7 | Resolving a case does not touch a still-PENDING first-response clock | Probably should require/force a response first. |
| A8 | Timestamps have whole-second precision | Matches fn_NowUtc truncation. |
| A9 | Holidays seeded: Qatar National Day only (sample) | Eid/other dates must be maintained. |
| A10 | Open pauses are not auto-closed when a case is cancelled | Decide desired behaviour. |
| A11 | Corrective/preventive actions in one table | Brief listed two entities. |
| A12 | Power Apps SQL connector and on-premises gateway are Premium/licensed features | Conflicts with "avoid paid dependencies"; confirm availability before Phase 8. |
