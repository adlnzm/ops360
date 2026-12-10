-- ============================================================================
-- Conventions for every procedure in this project
--   * SET XACT_ABORT ON; owns its transaction only when @@TRANCOUNT = 0, otherwise uses a SAVE point.
--   * Validation errors use THROW with documented numbers (docs/ERROR_CODES.md). Errors are never swallowed.
--   * @AsOfUtc is the evaluation "now" (NULL = real UTC now, truncated to seconds). It may not be in the future.
-- ============================================================================
CREATE OR ALTER PROCEDURE audit.usp_LogEvent
    @CaseId bigint, @CaseSLAId bigint = NULL, @EventType varchar(50), @EventAtUtc datetime2(0),
    @ActorEmployeeId int = NULL, @Details nvarchar(max) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT audit.CaseEvents (CaseId, CaseSLAId, EventType, EventAt, ActorEmployeeId, Details)
    VALUES (@CaseId, @CaseSLAId, @EventType, @EventAtUtc, @ActorEmployeeId, @Details);
END;
GO
-- Recomputes deadlines for clocks that are still PENDING. Completed / breached / N-A clocks are never touched
-- (no recalculation after completion). Original* deadline columns are never modified.
CREATE OR ALTER PROCEDURE sla.usp_RecalculateCaseSLADeadlines
    @CaseSLAId bigint, @AsOfUtc datetime2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AsOfUtc IS NULL SET @AsOfUtc = sla.fn_NowUtc();
    ELSE IF @AsOfUtc > sla.fn_NowUtc() THROW 50000, N'@AsOfUtc cannot be in the future.', 1;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_Recalc; END
        DECLARE @Cal int, @Start datetime2(0), @FrStatus varchar(15), @ResStatus varchar(15), @FrMin int, @ResMin int;
        SELECT @Cal = cs.CalendarId, @Start = cs.SLAStartAt, @FrStatus = cs.FirstResponseStatus, @ResStatus = cs.ResolutionStatus,
               @FrMin = h.FirstResponseTargetMinutes, @ResMin = h.ResolutionTargetMinutes
        FROM sla.CaseSLAs cs WITH (UPDLOCK, ROWLOCK)
        JOIN sla.CaseSLAPolicyHistory h ON h.HistoryId = cs.CurrentPolicyHistoryId
        WHERE cs.CaseSLAId = @CaseSLAId;
        IF @Cal IS NULL THROW 50001, N'CaseSLA not found.', 1;

        IF @FrStatus = 'PENDING'
        BEGIN
            DECLARE @FrPaused bigint = sla.fn_PausedBusinessSeconds(@CaseSLAId, 'FIRST_RESPONSE', @AsOfUtc);
            DECLARE @FrDue datetime2(0) = sla.fn_AddBusinessSeconds(@Cal, @Start, CAST(@FrMin AS bigint) * 60 + @FrPaused);
            IF @FrDue IS NULL THROW 50002, N'Business calendar has no working time; deadline cannot be calculated.', 1;
            UPDATE sla.CaseSLAs
            SET FirstResponseDueAt = @FrDue, FirstResponsePausedSeconds = @FrPaused, LastRecalculatedAt = SYSUTCDATETIME(),
                IsFirstResponsePaused = CASE WHEN EXISTS (SELECT 1 FROM sla.CaseSLAPauses p WHERE p.CaseSLAId = @CaseSLAId
                        AND p.PauseStatus = 'APPROVED' AND p.ResumedAt IS NULL AND p.PauseStartAt <= @AsOfUtc
                        AND p.PauseScope IN ('BOTH','FIRST_RESPONSE')) THEN 1 ELSE 0 END
            WHERE CaseSLAId = @CaseSLAId;
        END
        IF @ResStatus = 'PENDING'
        BEGIN
            DECLARE @ResPaused bigint = sla.fn_PausedBusinessSeconds(@CaseSLAId, 'RESOLUTION', @AsOfUtc);
            DECLARE @ResDue datetime2(0) = sla.fn_AddBusinessSeconds(@Cal, @Start, CAST(@ResMin AS bigint) * 60 + @ResPaused);
            IF @ResDue IS NULL THROW 50002, N'Business calendar has no working time; deadline cannot be calculated.', 1;
            UPDATE sla.CaseSLAs
            SET ResolutionDueAt = @ResDue, ResolutionPausedSeconds = @ResPaused, LastRecalculatedAt = SYSUTCDATETIME(),
                IsResolutionPaused = CASE WHEN EXISTS (SELECT 1 FROM sla.CaseSLAPauses p WHERE p.CaseSLAId = @CaseSLAId
                        AND p.PauseStatus = 'APPROVED' AND p.ResumedAt IS NULL AND p.PauseStartAt <= @AsOfUtc
                        AND p.PauseScope IN ('BOTH','RESOLUTION')) THEN 1 ELSE 0 END
            WHERE CaseSLAId = @CaseSLAId;
        END
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_Recalc;
        THROW;
    END CATCH
END;
GO
-- Records breaches for PENDING, un-paused clocks whose due time is strictly before @AsOfUtc.
-- BreachedAt = DueAt. One breach per (CaseSLA, type), enforced by a unique constraint AND a NOT EXISTS guard.
CREATE OR ALTER PROCEDURE sla.usp_EvaluateCaseSLABreaches
    @CaseSLAId bigint = NULL, @AsOfUtc datetime2(0) = NULL, @BreachesRecorded int = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AsOfUtc IS NULL SET @AsOfUtc = sla.fn_NowUtc();
    ELSE IF @AsOfUtc > sla.fn_NowUtc() THROW 50000, N'@AsOfUtc cannot be in the future.', 1;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END, @n1 int = 0, @n2 int = 0;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_Eval; END

        INSERT sla.CaseSLABreaches (CaseSLAId, BreachType, PolicyHistoryId, DueAt, BreachedAt, BreachStatus)
        SELECT cs.CaseSLAId, 'FIRST_RESPONSE', cs.CurrentPolicyHistoryId, cs.FirstResponseDueAt, cs.FirstResponseDueAt, 'OPEN'
        FROM sla.CaseSLAs cs
        WHERE (@CaseSLAId IS NULL OR cs.CaseSLAId = @CaseSLAId)
          AND cs.FirstResponseStatus = 'PENDING' AND cs.IsFirstResponsePaused = 0 AND cs.FirstResponseDueAt < @AsOfUtc
          AND NOT EXISTS (SELECT 1 FROM sla.CaseSLABreaches b WHERE b.CaseSLAId = cs.CaseSLAId AND b.BreachType = 'FIRST_RESPONSE');
        SET @n1 = @@ROWCOUNT;
        UPDATE sla.CaseSLAs SET FirstResponseStatus = 'BREACHED'
        WHERE (@CaseSLAId IS NULL OR CaseSLAId = @CaseSLAId)
          AND FirstResponseStatus = 'PENDING' AND IsFirstResponsePaused = 0 AND FirstResponseDueAt < @AsOfUtc;

        INSERT sla.CaseSLABreaches (CaseSLAId, BreachType, PolicyHistoryId, DueAt, BreachedAt, BreachStatus)
        SELECT cs.CaseSLAId, 'RESOLUTION', cs.CurrentPolicyHistoryId, cs.ResolutionDueAt, cs.ResolutionDueAt, 'OPEN'
        FROM sla.CaseSLAs cs
        WHERE (@CaseSLAId IS NULL OR cs.CaseSLAId = @CaseSLAId)
          AND cs.ResolutionStatus = 'PENDING' AND cs.IsResolutionPaused = 0 AND cs.ResolutionDueAt < @AsOfUtc
          AND NOT EXISTS (SELECT 1 FROM sla.CaseSLABreaches b WHERE b.CaseSLAId = cs.CaseSLAId AND b.BreachType = 'RESOLUTION');
        SET @n2 = @@ROWCOUNT;
        UPDATE sla.CaseSLAs SET ResolutionStatus = 'BREACHED'
        WHERE (@CaseSLAId IS NULL OR CaseSLAId = @CaseSLAId)
          AND ResolutionStatus = 'PENDING' AND IsResolutionPaused = 0 AND ResolutionDueAt < @AsOfUtc;

        SET @BreachesRecorded = @n1 + @n2;
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_Eval;
        THROW;
    END CATCH
END;
GO
