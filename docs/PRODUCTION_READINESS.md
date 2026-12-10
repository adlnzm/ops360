# Production readiness: what is NOT yet done
Implemented ≠ tested ≠ verified ≠ production-ready. Currently: **implemented (unverified)**.
Not done: execution of any test; concurrency tests (two sessions approving/resuming/resolving the same case; lock ordering between pause and CaseSLA rows could deadlock under load);
performance tests (the business-time functions loop per day and are scalar UDFs; views call them per row); security/permissions design (roles, EXECUTE-only grants);
backup/restore; data retention; Power BI model; Power Platform build; real holiday data; confirmation of targets and rules in ASSUMPTIONS_AND_OPEN_QUESTIONS.md.
