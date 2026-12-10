-- ===================== Pause request =====================
-- Errors: 50301 CaseSLA not found | 50302 reason required | 50303 invalid scope | 50304 pause start before SLA start
--         50305 pause start in the future | 50306 clock in scope is not PENDING (met / breached / N-A)
--         50307 duplicate pause | 50308 employee invalid
CREATE OR ALTER PROCEDURE sla.usp_RequestCaseSLAPause
    @CaseSLAId bigint, @PauseStartAtUtc datetime2(0), @Reason nvarchar(500), @RequestedByEmployeeId int,
    @PauseScope varchar(15) = 'RESOLUTION', @AsOfUtc datetime2(0) = NULL, @PauseId bigint = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AsOfUtc IS NULL SET @AsOfUtc = sla.fn_NowUtc();
    ELSE IF @AsOfUtc > sla.fn_NowUtc() THROW 50000, N'@AsOfUtc cannot be in the future.', 1;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_ReqPause; END
        DECLARE @CaseId bigint, @Start datetime2(0), @FrSt varchar(15), @RsSt varchar(15);
        SELECT @CaseId = CaseId, @Start = SLAStartAt, @FrSt = FirstResponseStatus, @RsSt = ResolutionStatus
        FROM sla.CaseSLAs WITH (UPDLOCK, ROWLOCK) WHERE CaseSLAId = @CaseSLAId;
        IF @CaseId IS NULL THROW 50301, N'CaseSLA not found.', 1;
        IF NOT EXISTS (SELECT 1 FROM ops.Employees WHERE EmployeeId = @RequestedByEmployeeId AND IsActive = 1) THROW 50308, N'Employee not found or inactive.', 1;
        IF @Reason IS NULL OR LEN(LTRIM(RTRIM(@Reason))) = 0 THROW 50302, N'A pause reason is required.', 1;
        IF @PauseScope NOT IN ('FIRST_RESPONSE','RESOLUTION','BOTH') THROW 50303, N'Invalid pause scope.', 1;
        IF @PauseStartAtUtc < @Start THROW 50304, N'Pause cannot start before the SLA start.', 1;
        IF @PauseStartAtUtc > @AsOfUtc THROW 50305, N'Pause start cannot be in the future.', 1;
        IF (@PauseScope IN ('FIRST_RESPONSE','BOTH') AND @FrSt <> 'PENDING') OR (@PauseScope IN ('RESOLUTION','BOTH') AND @RsSt <> 'PENDING')
            THROW 50306, N'The SLA clock in scope is already met, breached or not applicable; it cannot be paused.', 1;
        IF EXISTS (SELECT 1 FROM sla.CaseSLAPauses WHERE CaseSLAId = @CaseSLAId AND PauseScope = @PauseScope AND PauseStartAt = @PauseStartAtUtc AND PauseStatus <> 'REJECTED')
            THROW 50307, N'A pause with the same scope and start already exists.', 1;

        INSERT sla.CaseSLAPauses (CaseSLAId, PauseScope, PauseStartAt, Reason, PauseStatus, RequestedAt, RequestedByEmployeeId)
        VALUES (@CaseSLAId, @PauseScope, @PauseStartAtUtc, @Reason, 'PENDING', @AsOfUtc, @RequestedByEmployeeId);
        SET @PauseId = SCOPE_IDENTITY();
        EXEC audit.usp_LogEvent @CaseId = @CaseId, @CaseSLAId = @CaseSLAId, @EventType = 'SLA_PAUSE_REQUESTED', @EventAtUtc = @AsOfUtc,
             @ActorEmployeeId = @RequestedByEmployeeId, @Details = @Reason;
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_ReqPause;
        THROW;
    END CATCH
END;
GO
-- ===================== Pause approval =====================
-- Errors: 50311 pause not found | 50312 pause not PENDING | 50313 clock no longer pending (breached/met before approval)
--         50314 employee invalid
-- Breaches that occurred before the pause start are recorded first; if one in scope occurred, approval is refused.
CREATE OR ALTER PROCEDURE sla.usp_ApproveCaseSLAPause
    @PauseId bigint, @ApprovedByEmployeeId int, @DecisionNote nvarchar(500) = NULL, @AsOfUtc datetime2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AsOfUtc IS NULL SET @AsOfUtc = sla.fn_NowUtc();
    ELSE IF @AsOfUtc > sla.fn_NowUtc() THROW 50000, N'@AsOfUtc cannot be in the future.', 1;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_ApprPause; END
        DECLARE @SlaId bigint, @PStatus varchar(10), @PStart datetime2(0), @Scope varchar(15), @CaseId bigint;
        SELECT @SlaId = CaseSLAId, @PStatus = PauseStatus, @PStart = PauseStartAt, @Scope = PauseScope
        FROM sla.CaseSLAPauses WITH (UPDLOCK, ROWLOCK) WHERE PauseId = @PauseId;
        IF @SlaId IS NULL THROW 50311, N'Pause not found.', 1;
        IF @PStatus <> 'PENDING' THROW 50312, N'Only a pending pause can be approved.', 1;
        IF NOT EXISTS (SELECT 1 FROM ops.Employees WHERE EmployeeId = @ApprovedByEmployeeId AND IsActive = 1) THROW 50314, N'Employee not found or inactive.', 1;

        DECLARE @FrSt varchar(15), @RsSt varchar(15), @n int;
        SELECT @CaseId = CaseId FROM sla.CaseSLAs WITH (UPDLOCK, ROWLOCK) WHERE CaseSLAId = @SlaId;
        EXEC sla.usp_EvaluateCaseSLABreaches @CaseSLAId = @SlaId, @AsOfUtc = @PStart, @BreachesRecorded = @n OUTPUT;
        SELECT @FrSt = FirstResponseStatus, @RsSt = ResolutionStatus FROM sla.CaseSLAs WHERE CaseSLAId = @SlaId;
        IF (@Scope IN ('FIRST_RESPONSE','BOTH') AND @FrSt <> 'PENDING') OR (@Scope IN ('RESOLUTION','BOTH') AND @RsSt <> 'PENDING')
            THROW 50313, N'The SLA clock in scope is no longer pending (met or breached before the pause start).', 1;

        UPDATE sla.CaseSLAPauses SET PauseStatus = 'APPROVED', DecidedAt = @AsOfUtc, DecidedByEmployeeId = @ApprovedByEmployeeId, DecisionNote = @DecisionNote
        WHERE PauseId = @PauseId;
        EXEC sla.usp_RecalculateCaseSLADeadlines @CaseSLAId = @SlaId, @AsOfUtc = @AsOfUtc;
        EXEC sla.usp_EvaluateCaseSLABreaches @CaseSLAId = @SlaId, @AsOfUtc = @AsOfUtc, @BreachesRecorded = @n OUTPUT;
        EXEC audit.usp_LogEvent @CaseId = @CaseId, @CaseSLAId = @SlaId, @EventType = 'SLA_PAUSE_APPROVED', @EventAtUtc = @AsOfUtc,
             @ActorEmployeeId = @ApprovedByEmployeeId, @Details = @DecisionNote;
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_ApprPause;
        THROW;
    END CATCH
END;
GO
-- Errors: 50311 not found | 50312 not PENDING | 50314 employee invalid | 50315 rejection reason required
CREATE OR ALTER PROCEDURE sla.usp_RejectCaseSLAPause
    @PauseId bigint, @RejectedByEmployeeId int, @DecisionNote nvarchar(500), @AsOfUtc datetime2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AsOfUtc IS NULL SET @AsOfUtc = sla.fn_NowUtc();
    ELSE IF @AsOfUtc > sla.fn_NowUtc() THROW 50000, N'@AsOfUtc cannot be in the future.', 1;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_RejPause; END
        DECLARE @SlaId bigint, @PStatus varchar(10), @CaseId bigint;
        SELECT @SlaId = CaseSLAId, @PStatus = PauseStatus FROM sla.CaseSLAPauses WITH (UPDLOCK, ROWLOCK) WHERE PauseId = @PauseId;
        IF @SlaId IS NULL THROW 50311, N'Pause not found.', 1;
        IF @PStatus <> 'PENDING' THROW 50312, N'Only a pending pause can be rejected.', 1;
        IF NOT EXISTS (SELECT 1 FROM ops.Employees WHERE EmployeeId = @RejectedByEmployeeId AND IsActive = 1) THROW 50314, N'Employee not found or inactive.', 1;
        IF @DecisionNote IS NULL OR LEN(LTRIM(RTRIM(@DecisionNote))) = 0 THROW 50315, N'A rejection reason is required.', 1;
        SELECT @CaseId = CaseId FROM sla.CaseSLAs WHERE CaseSLAId = @SlaId;
        UPDATE sla.CaseSLAPauses SET PauseStatus = 'REJECTED', DecidedAt = @AsOfUtc, DecidedByEmployeeId = @RejectedByEmployeeId, DecisionNote = @DecisionNote
        WHERE PauseId = @PauseId;
        EXEC audit.usp_LogEvent @CaseId = @CaseId, @CaseSLAId = @SlaId, @EventType = 'SLA_PAUSE_REJECTED', @EventAtUtc = @AsOfUtc,
             @ActorEmployeeId = @RejectedByEmployeeId, @Details = @DecisionNote;
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_RejPause;
        THROW;
    END CATCH
END;
GO
-- ===================== Resumption =====================
-- Errors: 50321 pause not found | 50322 pause not APPROVED | 50323 already resumed | 50324 resume before pause start
--         50325 resume in the future | 50326 employee invalid
-- For still-pending clocks deadlines are recalculated. For clocks already completed (e.g. case resolved while
-- the pause was open) the stored deadline/outcome is NOT recalculated; only the pause record is closed.
-- Original* deadlines and the history rows are never overwritten.
CREATE OR ALTER PROCEDURE sla.usp_ResumeCaseSLAPause
    @PauseId bigint, @ResumedByEmployeeId int, @ResumedAtUtc datetime2(0) = NULL, @AsOfUtc datetime2(0) = NULL,
    @PausedBusinessSeconds bigint = NULL OUTPUT, @NewFirstResponseDueAt datetime2(0) = NULL OUTPUT, @NewResolutionDueAt datetime2(0) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AsOfUtc IS NULL SET @AsOfUtc = sla.fn_NowUtc();
    ELSE IF @AsOfUtc > sla.fn_NowUtc() THROW 50000, N'@AsOfUtc cannot be in the future.', 1;
    IF @ResumedAtUtc IS NULL SET @ResumedAtUtc = @AsOfUtc;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_ResumePause; END
        DECLARE @SlaId bigint, @PStatus varchar(10), @PStart datetime2(0), @AlreadyResumed datetime2(0), @CaseId bigint, @Cal int;
        SELECT @SlaId = CaseSLAId, @PStatus = PauseStatus, @PStart = PauseStartAt, @AlreadyResumed = ResumedAt
        FROM sla.CaseSLAPauses WITH (UPDLOCK, ROWLOCK) WHERE PauseId = @PauseId;
        IF @SlaId IS NULL THROW 50321, N'Pause not found.', 1;
        IF @PStatus <> 'APPROVED' THROW 50322, N'Only an approved pause can be resumed.', 1;
        IF @AlreadyResumed IS NOT NULL THROW 50323, N'This pause has already been resumed.', 1;
        IF NOT EXISTS (SELECT 1 FROM ops.Employees WHERE EmployeeId = @ResumedByEmployeeId AND IsActive = 1) THROW 50326, N'Employee not found or inactive.', 1;
        IF @ResumedAtUtc < @PStart THROW 50324, N'Resumption cannot precede the pause start.', 1;
        IF @ResumedAtUtc > @AsOfUtc THROW 50325, N'Resumption time cannot be in the future.', 1;

        SELECT @CaseId = CaseId, @Cal = CalendarId FROM sla.CaseSLAs WITH (UPDLOCK, ROWLOCK) WHERE CaseSLAId = @SlaId;
        UPDATE sla.CaseSLAPauses SET ResumedAt = @ResumedAtUtc, ResumedByEmployeeId = @ResumedByEmployeeId WHERE PauseId = @PauseId;

        DECLARE @n int;
        EXEC sla.usp_RecalculateCaseSLADeadlines @CaseSLAId = @SlaId, @AsOfUtc = @AsOfUtc;
        UPDATE sla.CaseSLAs
        SET IsFirstResponsePaused = CASE WHEN EXISTS (SELECT 1 FROM sla.CaseSLAPauses p WHERE p.CaseSLAId = @SlaId AND p.PauseStatus = 'APPROVED'
                    AND p.ResumedAt IS NULL AND p.PauseStartAt <= @AsOfUtc AND p.PauseScope IN ('BOTH','FIRST_RESPONSE')) THEN 1 ELSE 0 END,
            IsResolutionPaused = CASE WHEN EXISTS (SELECT 1 FROM sla.CaseSLAPauses p WHERE p.CaseSLAId = @SlaId AND p.PauseStatus = 'APPROVED'
                    AND p.ResumedAt IS NULL AND p.PauseStartAt <= @AsOfUtc AND p.PauseScope IN ('BOTH','RESOLUTION')) THEN 1 ELSE 0 END
        WHERE CaseSLAId = @SlaId;
        EXEC sla.usp_EvaluateCaseSLABreaches @CaseSLAId = @SlaId, @AsOfUtc = @AsOfUtc, @BreachesRecorded = @n OUTPUT;

        SET @PausedBusinessSeconds = sla.fn_BusinessSecondsBetween(@Cal, @PStart, @ResumedAtUtc);
        SELECT @NewFirstResponseDueAt = FirstResponseDueAt, @NewResolutionDueAt = ResolutionDueAt FROM sla.CaseSLAs WHERE CaseSLAId = @SlaId;
        DECLARE @Det nvarchar(max) = (SELECT @PauseId AS pauseId, @PStart AS pauseStart, @ResumedAtUtc AS resumedAt, @PausedBusinessSeconds AS pausedBusinessSeconds,
                                             @NewResolutionDueAt AS resolutionDueAt FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
        EXEC audit.usp_LogEvent @CaseId = @CaseId, @CaseSLAId = @SlaId, @EventType = 'SLA_PAUSE_RESUMED', @EventAtUtc = @ResumedAtUtc,
             @ActorEmployeeId = @ResumedByEmployeeId, @Details = @Det;
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_ResumePause;
        THROW;
    END CATCH
END;
GO
