-- Whole-second UTC "now" (truncated, never rounded up, so "not in the future" checks are safe).
CREATE OR ALTER FUNCTION sla.fn_NowUtc()
RETURNS datetime2(0)
AS
BEGIN
    DECLARE @n datetime2(7) = SYSUTCDATETIME();
    RETURN CAST(DATEADD(MILLISECOND, -DATEPART(MILLISECOND, @n), @n) AS datetime2(0));
END;
GO
-- Business seconds between two UTC instants on a calendar. Holidays/hours are read from calendar tables.
-- Calendar hours/holidays are LOCAL; UtcOffsetMinutes converts. DayOfWeek 0=Sunday (1900-01-07 was a Sunday).
CREATE OR ALTER FUNCTION sla.fn_BusinessSecondsBetween (@CalendarId int, @FromUtc datetime2(0), @ToUtc datetime2(0))
RETURNS bigint
AS
BEGIN
    IF @FromUtc IS NULL OR @ToUtc IS NULL OR @ToUtc <= @FromUtc RETURN 0;
    DECLARE @Offset int = (SELECT UtcOffsetMinutes FROM sla.BusinessCalendars WHERE CalendarId = @CalendarId);
    IF @Offset IS NULL RETURN NULL;
    DECLARE @FromL datetime2(0) = DATEADD(MINUTE, @Offset, @FromUtc);
    DECLARE @ToL   datetime2(0) = DATEADD(MINUTE, @Offset, @ToUtc);
    DECLARE @Total bigint = 0, @D date = CAST(@FromL AS date), @Last date = CAST(@ToL AS date);
    DECLARE @St time(0), @En time(0), @Open datetime2(0), @Close datetime2(0), @S datetime2(0), @E datetime2(0);
    WHILE @D <= @Last
    BEGIN
        SET @St = NULL; SET @En = NULL;
        SELECT @St = StartTime, @En = EndTime
        FROM sla.BusinessCalendarWorkingHours
        WHERE CalendarId = @CalendarId AND [DayOfWeek] = (DATEDIFF(DAY, '19000107', @D) % 7);
        IF @St IS NOT NULL AND NOT EXISTS (SELECT 1 FROM sla.BusinessCalendarHolidays WHERE CalendarId = @CalendarId AND HolidayDate = @D)
        BEGIN
            SET @Open  = DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS time(0)), @St), CAST(@D AS datetime2(0)));
            SET @Close = DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS time(0)), @En), CAST(@D AS datetime2(0)));
            SET @S = CASE WHEN @FromL > @Open  THEN @FromL ELSE @Open  END;
            SET @E = CASE WHEN @ToL   < @Close THEN @ToL   ELSE @Close END;
            IF @E > @S SET @Total = @Total + DATEDIFF(SECOND, @S, @E);
        END
        SET @D = DATEADD(DAY, 1, @D);
    END
    RETURN @Total;
END;
GO
-- Adds business seconds to a UTC start instant. A start outside working time begins at the next opening.
-- If the remainder ends exactly at closing time the result is the closing time (not next opening).
CREATE OR ALTER FUNCTION sla.fn_AddBusinessSeconds (@CalendarId int, @StartUtc datetime2(0), @Seconds bigint)
RETURNS datetime2(0)
AS
BEGIN
    IF @StartUtc IS NULL OR @Seconds IS NULL OR @Seconds < 0 RETURN NULL;
    DECLARE @Offset int = (SELECT UtcOffsetMinutes FROM sla.BusinessCalendars WHERE CalendarId = @CalendarId);
    IF @Offset IS NULL RETURN NULL;
    DECLARE @Cur datetime2(0) = DATEADD(MINUTE, @Offset, @StartUtc);
    DECLARE @Rem bigint = @Seconds, @D date = CAST(@Cur AS date), @Guard int = 0, @Avail bigint;
    DECLARE @St time(0), @En time(0), @Open datetime2(0), @Close datetime2(0), @S datetime2(0);
    WHILE @Guard < 4000
    BEGIN
        SET @Guard = @Guard + 1;
        SET @St = NULL; SET @En = NULL;
        SELECT @St = StartTime, @En = EndTime
        FROM sla.BusinessCalendarWorkingHours
        WHERE CalendarId = @CalendarId AND [DayOfWeek] = (DATEDIFF(DAY, '19000107', @D) % 7);
        IF @St IS NOT NULL AND NOT EXISTS (SELECT 1 FROM sla.BusinessCalendarHolidays WHERE CalendarId = @CalendarId AND HolidayDate = @D)
        BEGIN
            SET @Open  = DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS time(0)), @St), CAST(@D AS datetime2(0)));
            SET @Close = DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS time(0)), @En), CAST(@D AS datetime2(0)));
            SET @S = CASE WHEN @Cur > @Open THEN @Cur ELSE @Open END;
            IF @S < @Close
            BEGIN
                SET @Avail = DATEDIFF(SECOND, @S, @Close);
                IF @Rem <= @Avail RETURN DATEADD(MINUTE, -@Offset, DATEADD(SECOND, CAST(@Rem AS int), @S));
                SET @Rem = @Rem - @Avail;
            END
        END
        SET @D = DATEADD(DAY, 1, @D);
        SET @Cur = CAST(@D AS datetime2(0));
    END
    RETURN NULL;   -- calendar has no usable working time
END;
GO
-- Business seconds excluded by APPROVED pauses for a clock, capped at @CapUtc.
-- Pending/rejected pauses are ignored. Open pauses end at the cap. Overlaps are merged (never double-counted).
CREATE OR ALTER FUNCTION sla.fn_PausedBusinessSeconds (@CaseSLAId bigint, @Clock varchar(15), @CapUtc datetime2(0))
RETURNS bigint
AS
BEGIN
    DECLARE @Cal int = (SELECT CalendarId FROM sla.CaseSLAs WHERE CaseSLAId = @CaseSLAId);
    IF @Cal IS NULL RETURN NULL;
    DECLARE @Total bigint;
    ;WITH p AS (
        SELECT PauseStartAt AS s,
               CASE WHEN ResumedAt IS NULL OR ResumedAt > @CapUtc THEN @CapUtc ELSE ResumedAt END AS e
        FROM sla.CaseSLAPauses
        WHERE CaseSLAId = @CaseSLAId AND PauseStatus = 'APPROVED' AND PauseStartAt < @CapUtc
          AND (PauseScope = 'BOTH' OR PauseScope = @Clock)
    ), x AS (
        SELECT s, e, MAX(e) OVER (ORDER BY s, e ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS prevmax FROM p
    ), g AS (
        SELECT s, e, SUM(CASE WHEN prevmax IS NULL OR s > prevmax THEN 1 ELSE 0 END) OVER (ORDER BY s, e ROWS UNBOUNDED PRECEDING) AS gid FROM x
    ), m AS (
        SELECT MIN(s) AS s, MAX(e) AS e FROM g GROUP BY gid
    )
    SELECT @Total = SUM(sla.fn_BusinessSecondsBetween(@Cal, s, e)) FROM m;
    RETURN ISNULL(@Total, 0);
END;
GO
