# Deployment
1. Confirm `SELECT @@VERSION` ≥ 2016 SP1 and a sqlcmd install. 2. Dry-run: `Deploy-Database.ps1 -DryRun`. 3. Deploy with sample data + test support to a **development** instance only.
4. `Run-Tests.ps1`; keep `docs/evidence/`. 5. Fix failures with exact error text. 6. Do not deploy `test` schema or sample seed (900_*) to production.
Scripts use `sqlcmd -I` (QUOTED_IDENTIFIER ON) because filtered indexes require it. No credentials are stored; Windows authentication is assumed.
Scheduling: run `EXEC sla.usp_EvaluateCaseSLABreaches @CaseSLAId = NULL;` periodically (SQL Agent is unavailable on Express; use Windows Task Scheduler + sqlcmd or a Power Automate recurrence).
