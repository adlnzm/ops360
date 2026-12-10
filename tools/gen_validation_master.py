"""Regenerates docs/VALIDATION_MASTER.md from the generated test files. Statuses are only changed by humans after real runs."""
import re, os
R = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
groups = [('V1','Policy rejection rules','tests/database/policy/v1_policy_rejection.sql','1','OWNER-REPORTED PASS'),
 ('V2','First-response SLA','tests/database/communications/v2_first_response.sql','2','OWNER-REPORTED PASS'),
 ('V3','Pause lifecycle','tests/database/sla/v3_pause_lifecycle.sql','3','OWNER-REPORTED PASS'),
 ('V4','SLA lifecycle','tests/database/sla/v4_sla_lifecycle.sql','4','OWNER-REPORTED PASS'),
 ('V5','Breach management','tests/database/sla/v5_breach_management.sql','5','OWNER-REPORTED PASS'),
 ('V6','Policy-history integrity','tests/database/policy/v6_policy_history_integrity.sql','6','OWNER-REPORTED PASS'),
 ('V0','Initial assignment (supplementary)','tests/database/sla/v0_initial_assignment.sql','-','OWNER-REPORTED PASS'),
 ('CL','Case lifecycle (Phase 2)','tests/database/case_lifecycle/case_lifecycle.sql','-','OWNER-REPORTED PASS'),
 ('AS','Assignments (Phase 5)','tests/database/assignments/assignments.sql','-','OWNER-REPORTED PASS'),
 ('IN','Incidents (Phase 4)','tests/database/incidents/incidents.sql','-','OWNER-REPORTED PASS'),
 ('DL','Deliveries (Phase 6)','tests/database/deliveries/deliveries.sql','-','OWNER-REPORTED PASS'),
 ('IT','Integration','tests/integration/end_to_end.sql','-','OWNER-REPORTED PASS'),
 ('RP','Reporting reconciliation','tests/reporting/reporting_reconciliation.sql','-','OWNER-REPORTED PASS'),
 ('RF','Reporting fact views & KPI definitions (NEW in 0.2.0)','tests/reporting/reporting_fact_views.sql','-','NOT EXECUTED')]
o = ["# VALIDATION MASTER", "",
"**How to read the Status column**",
"- `OWNER-REPORTED PASS` - the project owner reported that the first 13 groups (124 scenarios) ran with 0 failures against their database. The author of this file did not see the raw output, so it is recorded as reported, not independently verified. Keep the raw `docs/evidence/*.txt` files from `scripts/Run-Tests.ps1` as proof.",
"- `NOT EXECUTED` - written but never run (group RF, added with the demo-data release).",
"- Demo-data validation (`scripts/Validate-DemoData.sql`) is a separate suite: see `docs/evidence/demo_data_validation.md` - **NOT EXECUTED**.", "",
"A group is COMPLETE only when every scenario shows PASS in a run whose raw output is retained.", "",
"Expected values were derived from the business rules and cross-checked with an independent Python model (`tools/reference_model.py`).", "",
"| Group | Formal validation | Scenarios | Status | Test script |","|---|---|---|---|---|"]
det = []; tot = 0
for g, title, path, f, status in groups:
    txt = open(os.path.join(R, path)).read()
    sc = re.findall(r"-- ---- ([A-Z0-9\-]+): (.*)\n.*?@Exp = N'((?:[^']|'')*)'", txt); tot += len(sc)
    o.append(f"| {g} | {'Formal ' + f + ' - ' if f != '-' else ''}{title} | {len(sc)} | {status} | `{path}` |")
    det.append(f"\n## {g} - {title}\nScript: `{path}` (rollback-only; each scenario in its own transaction).\n\n| Scenario | Description | Expected | Actual | Result |\n|---|---|---|---|---|")
    for sid, desc, exp in sc: det.append(f"| {sid} | {desc} | `{exp.replace('|','/')}` | - | {'reported pass' if status.startswith('OWNER') else 'NOT RUN'} |")
o.append(f"\nTotal scenarios documented: {tot}.")
o += det
o += ["", "## Known limitations",
"- Single-session scripts: no concurrency (two simultaneous sessions) coverage - see docs/PRODUCTION_READINESS.md.",
"- Failure atomicity is tested for validation failures (IT-02), not for mid-procedure runtime faults.",
"- Expected values depend on the illustrative seed policies (15/240, 30/480, 60/780, 240/1560 minutes) and the Qatar calendar seed.",
"- RF-11 expects the sample holiday 2026-12-18 from seed_data/010; RF-13 expects employee EMP-0001; both are part of the reference seed."]
open(os.path.join(R, 'docs', 'VALIDATION_MASTER.md'), 'w').write("\n".join(o) + "\n"); print('master regenerated:', tot, 'scenarios')
