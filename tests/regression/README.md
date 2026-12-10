# Regression
The regression suite is the whole `tests/` tree run by `scripts/Run-Tests.ps1` (every group, rollback-only).
Re-run after any change to a procedure, function, view, calendar or policy seed. Tests are generated: edit `tools/generate_tests*.py`, then run both generators and regenerate `docs/VALIDATION_MASTER.md` content.
