-- Qatar-local calendar date key (yyyymmdd) for a UTC instant. Offset comes from the QATAR_STD calendar row (no hard-coded +3).
CREATE OR ALTER FUNCTION rpt.fn_LocalDateKey (@Utc datetime2(0))
RETURNS int
AS
BEGIN
    IF @Utc IS NULL RETURN NULL;
    DECLARE @L datetime2(0) = DATEADD(MINUTE, (SELECT UtcOffsetMinutes FROM sla.BusinessCalendars WHERE CalendarCode = 'QATAR_STD'), @Utc);
    RETURN YEAR(@L) * 10000 + MONTH(@L) * 100 + DAY(@L);
END;
GO
