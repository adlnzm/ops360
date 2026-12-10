-- Schemas by business domain. Convention: ALL timestamps are UTC, datetime2(0) (whole seconds) for
-- business/SLA timestamps. Business calendars hold a fixed UTC offset (Qatar = +180 min, no DST).
IF SCHEMA_ID(N'ops')   IS NULL EXEC (N'CREATE SCHEMA ops');
IF SCHEMA_ID(N'crm')   IS NULL EXEC (N'CREATE SCHEMA crm');
IF SCHEMA_ID(N'comm')  IS NULL EXEC (N'CREATE SCHEMA comm');
IF SCHEMA_ID(N'sla')   IS NULL EXEC (N'CREATE SCHEMA sla');
IF SCHEMA_ID(N'inc')   IS NULL EXEC (N'CREATE SCHEMA inc');
IF SCHEMA_ID(N'logi')  IS NULL EXEC (N'CREATE SCHEMA logi');
IF SCHEMA_ID(N'audit') IS NULL EXEC (N'CREATE SCHEMA audit');
IF SCHEMA_ID(N'rpt')   IS NULL EXEC (N'CREATE SCHEMA rpt');
GO
