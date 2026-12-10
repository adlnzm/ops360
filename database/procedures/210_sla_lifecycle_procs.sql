-- ===================== Initial assignment =====================
-- Errors: 50101 case not found | 50102 terminal/resolved case | 50103 SLA already assigned
--         50104 no matching policy | 50105 ambiguous policy match | 50106 case created after @AsOfUtc
CREATE OR ALTER PROCEDURE sla.usp_AssignInitialCaseSLA
    @CaseId bigint, @AssignedByEmployeeId int = NULL, @AsOfUtc datetime2(0) = NULL, @CaseSLAId bigint = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AsOfUtc IS NULL SET @AsOfUtc = sla.fn_NowUtc();
    ELSE IF @AsOfUtc > sla.fn_NowUtc() THROW 50000, N'@AsOfUtc cannot be in the future.', 1;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_AssignSLA; END
        DECLARE @Created datetime2(0), @PriorityId tinyint, @Terminal bit, @Resolved bit;
        SELECT @Created = c.CreatedAt, @PriorityId = c.PriorityId, @Terminal = s.IsTerminal, @Resolved = s.IsResolvedState
        FROM crm.ServiceCases c WITH (UPDLOCK, ROWLOCK) JOIN crm.CaseStatuses s ON s.StatusId = c.StatusId
        WHERE c.CaseId = @CaseId;
        IF @Created IS NULL THROW 50101, N'Case not found.', 1;
        IF @Terminal = 1 OR @Resolved = 1 THROW 50102, N'SLA cannot be assigned to a resolved, closed or cancelled case.', 1;
        IF @Created > @AsOfUtc THROW 50106, N'Case creation time is after the evaluation time.', 1;
        IF EXISTS (SELECT 1 FROM sla.CaseSLAs WHERE CaseId = @CaseId) THROW 50103, N'An SLA is already assigned to this case.', 1;

        DECLARE @Matches int;
        SELECT @Matches = COUNT(*)
        FROM sla.SLAPolicies p JOIN sla.BusinessCalendars bc ON bc.CalendarId = p.CalendarId
        WHERE p.PriorityId = @PriorityId AND p.IsActive = 1 AND bc.IsActive = 1
          AND p.EffectiveFrom <= @Created AND (p.EffectiveTo IS NULL OR p.EffectiveTo >= @Created)
          AND bc.EffectiveFrom <= @Created AND (bc.EffectiveTo IS NULL OR bc.EffectiveTo >= @Created);
        IF @Matches = 0 THROW 50104, N'No active, effective SLA policy matches the case priority.', 1;
        IF @Matches > 1 THROW 50105, N'More than one SLA policy matches the case priority (ambiguous).', 1;

        DECLARE @PolicyId int, @Cal int, @FrMin int, @ResMin int;
        SELECT @PolicyId = p.PolicyId, @Cal = p.CalendarId, @FrMin = p.FirstResponseTargetMinutes, @ResMin = p.ResolutionTargetMinutes
        FROM sla.SLAPolicies p JOIN sla.BusinessCalendars bc ON bc.CalendarId = p.CalendarId
        WHERE p.PriorityId = @PriorityId AND p.IsActive = 1 AND bc.IsActive = 1
          AND p.EffectiveFrom <= @Created AND (p.EffectiveTo IS NULL OR p.EffectiveTo >= @Created)
          AND bc.EffectiveFrom <= @Created AND (bc.EffectiveTo IS NULL OR bc.EffectiveTo >= @Created);

        DECLARE @FrDue datetime2(0) = sla.fn_AddBusinessSeconds(@Cal, @Created, CAST(@FrMin AS bigint) * 60);
        DECLARE @ResDue datetime2(0) = sla.fn_AddBusinessSeconds(@Cal, @Created, CAST(@ResMin AS bigint) * 60);
        IF @FrDue IS NULL OR @ResDue IS NULL THROW 50002, N'Business calendar has no working time; deadline cannot be calculated.', 1;

        INSERT sla.CaseSLAs (CaseId, CalendarId, SLAStartAt, FirstResponseDueAt, OriginalFirstResponseDueAt, ResolutionDueAt, OriginalResolutionDueAt)
        VALUES (@CaseId, @Cal, @Created, @FrDue, @FrDue, @ResDue, @ResDue);
        SET @CaseSLAId = SCOPE_IDENTITY();

        DECLARE @HistId int;
        INSERT sla.CaseSLAPolicyHistory (CaseSLAId, PolicyId, CalendarId, FirstResponseTargetMinutes, ResolutionTargetMinutes, EffectiveFrom,
                                         FirstResponseDueAt, ResolutionDueAt, ChangeReason, ChangedByEmployeeId)
        VALUES (@CaseSLAId, @PolicyId, @Cal, @FrMin, @ResMin, @Created, @FrDue, @ResDue, N'Initial SLA assignment', @AssignedByEmployeeId);
        SET @HistId = SCOPE_IDENTITY();
        UPDATE sla.CaseSLAs SET CurrentPolicyHistoryId = @HistId WHERE CaseSLAId = @CaseSLAId;

        -- A qualifying response may already exist from before the SLA row was created.
        DECLARE @CommId bigint, @Rec bit, @Rsn varchar(40), @n int;
        SELECT TOP (1) @CommId = c.CommunicationId
        FROM comm.CaseCommunications c JOIN comm.CommunicationQualifications q ON q.CommunicationId = c.CommunicationId
        WHERE c.CaseId = @CaseId AND q.IsQualifying = 1 AND c.OccurredAt <= @AsOfUtc
        ORDER BY c.OccurredAt, c.CommunicationId;
        IF @CommId IS NOT NULL
            EXEC sla.usp_RecordCaseFirstResponse @CommunicationId = @CommId, @AsOfUtc = @AsOfUtc, @Recorded = @Rec OUTPUT, @ReasonCode = @Rsn OUTPUT;

        -- Immediately-breached deadlines (late assignment) are recorded now, with BreachedAt = DueAt.
        EXEC sla.usp_EvaluateCaseSLABreaches @CaseSLAId = @CaseSLAId, @AsOfUtc = @AsOfUtc, @BreachesRecorded = @n OUTPUT;

        DECLARE @Det nvarchar(max) = (SELECT @PolicyId AS policyId, @FrDue AS firstResponseDueAt, @ResDue AS resolutionDueAt FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
        EXEC audit.usp_LogEvent @CaseId = @CaseId, @CaseSLAId = @CaseSLAId, @EventType = 'SLA_ASSIGNED', @EventAtUtc = @AsOfUtc,
             @ActorEmployeeId = @AssignedByEmployeeId, @Details = @Det;
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_AssignSLA;
        THROW;
    END CATCH
END;
GO
-- ===================== Policy change =====================
-- Errors: 50201 CaseSLA not found | 50202 completed/not-applicable SLA | 50203 same policy | 50204 policy not found
--         50205 policy inactive | 50206 policy not effective at @EffectiveAtUtc (future-effective or expired)
--         50207 different calendar | 50208 effective before SLA start | 50209 effective in the future
--         50210 effective not after current history row (chronology) | 50211 reason required | 50212 employee invalid
-- Semantics: breaches that occurred BEFORE @EffectiveAtUtc are recorded against the OLD history row first.
--            Pending deadlines are then recomputed from SLA start using the NEW targets (+ approved pause time).
CREATE OR ALTER PROCEDURE sla.usp_ChangeCaseSLAPolicy
    @CaseSLAId bigint, @NewPolicyId int, @EffectiveAtUtc datetime2(0), @Reason nvarchar(500), @ChangedByEmployeeId int,
    @AsOfUtc datetime2(0) = NULL, @NewHistoryId int = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AsOfUtc IS NULL SET @AsOfUtc = sla.fn_NowUtc();
    ELSE IF @AsOfUtc > sla.fn_NowUtc() THROW 50000, N'@AsOfUtc cannot be in the future.', 1;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_ChgPolicy; END
        DECLARE @CaseId bigint, @Start datetime2(0), @Cal int, @CurHist int, @CurPolicy int, @CurFrom datetime2(0), @RsSt varchar(15);
        SELECT @CaseId = cs.CaseId, @Start = cs.SLAStartAt, @Cal = cs.CalendarId, @CurHist = h.HistoryId, @CurPolicy = h.PolicyId,
               @CurFrom = h.EffectiveFrom, @RsSt = cs.ResolutionStatus
        FROM sla.CaseSLAs cs WITH (UPDLOCK, ROWLOCK) JOIN sla.CaseSLAPolicyHistory h ON h.HistoryId = cs.CurrentPolicyHistoryId
        WHERE cs.CaseSLAId = @CaseSLAId;
        IF @CaseId IS NULL THROW 50201, N'CaseSLA not found.', 1;
        IF @Reason IS NULL OR LEN(LTRIM(RTRIM(@Reason))) = 0 THROW 50211, N'A change reason is required.', 1;
        IF NOT EXISTS (SELECT 1 FROM ops.Employees WHERE EmployeeId = @ChangedByEmployeeId AND IsActive = 1) THROW 50212, N'Employee not found or inactive.', 1;
        IF @RsSt IN ('MET','MET_LATE','NOT_APPLICABLE') THROW 50202, N'Policy changes are not supported for completed or cancelled cases.', 1;

        DECLARE @NewCal int, @NewActive bit, @NewFrom datetime2(0), @NewTo datetime2(0), @NewFr int, @NewRes int;
        SELECT @NewCal = CalendarId, @NewActive = IsActive, @NewFrom = EffectiveFrom, @NewTo = EffectiveTo,
               @NewFr = FirstResponseTargetMinutes, @NewRes = ResolutionTargetMinutes
        FROM sla.SLAPolicies WHERE PolicyId = @NewPolicyId;
        IF @NewCal IS NULL THROW 50204, N'Replacement policy not found.', 1;
        IF @NewPolicyId = @CurPolicy THROW 50203, N'Replacement policy is the same as the current policy.', 1;
        IF @NewActive = 0 THROW 50205, N'Replacement policy is inactive.', 1;
        IF @NewCal <> @Cal THROW 50207, N'Replacement policy uses a different business calendar.', 1;
        IF @EffectiveAtUtc < @Start THROW 50208, N'Effective time precedes the SLA start.', 1;
        IF @EffectiveAtUtc > @AsOfUtc THROW 50209, N'Effective time cannot be in the future.', 1;
        IF @EffectiveAtUtc <= @CurFrom THROW 50210, N'Effective time must be after the current policy-history row became effective.', 1;
        IF @NewFrom > @EffectiveAtUtc OR (@NewTo IS NOT NULL AND @NewTo < @EffectiveAtUtc)
            THROW 50206, N'Replacement policy is not effective at the requested effective time.', 1;

        DECLARE @n int;
        EXEC sla.usp_EvaluateCaseSLABreaches @CaseSLAId = @CaseSLAId, @AsOfUtc = @EffectiveAtUtc, @BreachesRecorded = @n OUTPUT;  -- old-policy breaches first

        UPDATE sla.CaseSLAPolicyHistory SET EffectiveTo = @EffectiveAtUtc WHERE HistoryId = @CurHist;
        INSERT sla.CaseSLAPolicyHistory (CaseSLAId, PolicyId, CalendarId, FirstResponseTargetMinutes, ResolutionTargetMinutes, EffectiveFrom,
                                         PreviousHistoryId, ChangeReason, ChangedByEmployeeId)
        VALUES (@CaseSLAId, @NewPolicyId, @NewCal, @NewFr, @NewRes, @EffectiveAtUtc, @CurHist, @Reason, @ChangedByEmployeeId);
        SET @NewHistoryId = SCOPE_IDENTITY();
        UPDATE sla.CaseSLAs SET CurrentPolicyHistoryId = @NewHistoryId WHERE CaseSLAId = @CaseSLAId;

        EXEC sla.usp_RecalculateCaseSLADeadlines @CaseSLAId = @CaseSLAId, @AsOfUtc = @AsOfUtc;
        UPDATE h SET FirstResponseDueAt = cs.FirstResponseDueAt, ResolutionDueAt = cs.ResolutionDueAt
        FROM sla.CaseSLAPolicyHistory h JOIN sla.CaseSLAs cs ON cs.CaseSLAId = h.CaseSLAId WHERE h.HistoryId = @NewHistoryId;
        EXEC sla.usp_EvaluateCaseSLABreaches @CaseSLAId = @CaseSLAId, @AsOfUtc = @AsOfUtc, @BreachesRecorded = @n OUTPUT;

        DECLARE @Det nvarchar(max) = (SELECT @CurPolicy AS fromPolicyId, @NewPolicyId AS toPolicyId, @EffectiveAtUtc AS effectiveAt FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
        EXEC audit.usp_LogEvent @CaseId = @CaseId, @CaseSLAId = @CaseSLAId, @EventType = 'SLA_POLICY_CHANGED', @EventAtUtc = @EffectiveAtUtc,
             @ActorEmployeeId = @ChangedByEmployeeId, @Details = @Det;
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_ChgPolicy;
        THROW;
    END CATCH
END;
GO
-- ===================== Completion / cancellation (called by crm.usp_TransitionCaseStatus) =====================
-- The FIRST resolution outcome is retained: reopening and resolving again never re-evaluates the SLA.
CREATE OR ALTER PROCEDURE sla.usp_CompleteCaseResolution
    @CaseId bigint, @CompletedAtUtc datetime2(0), @ActorEmployeeId int = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_CompleteRes; END
        DECLARE @SlaId bigint, @Status varchar(15);
        SELECT @SlaId = CaseSLAId, @Status = ResolutionStatus FROM sla.CaseSLAs WITH (UPDLOCK, ROWLOCK) WHERE CaseId = @CaseId;
        IF @SlaId IS NOT NULL AND @Status IN ('PENDING','BREACHED')
        BEGIN
            DECLARE @n int, @Due datetime2(0), @New varchar(15);
            EXEC sla.usp_RecalculateCaseSLADeadlines @CaseSLAId = @SlaId, @AsOfUtc = @CompletedAtUtc;
            EXEC sla.usp_EvaluateCaseSLABreaches @CaseSLAId = @SlaId, @AsOfUtc = @CompletedAtUtc, @BreachesRecorded = @n OUTPUT;
            SELECT @Due = ResolutionDueAt FROM sla.CaseSLAs WHERE CaseSLAId = @SlaId;
            SET @New = CASE WHEN @CompletedAtUtc <= @Due THEN 'MET' ELSE 'MET_LATE' END;
            UPDATE sla.CaseSLAs SET ResolutionStatus = @New, ResolutionCompletedAt = @CompletedAtUtc WHERE CaseSLAId = @SlaId;
            UPDATE sla.CaseSLABreaches
            SET BreachStatus = CASE WHEN @New = 'MET' THEN 'VOIDED_BY_CORRECTION' ELSE 'CLOSED_ON_COMPLETION' END, ClosedAt = @CompletedAtUtc
            WHERE CaseSLAId = @SlaId AND BreachType = 'RESOLUTION' AND BreachStatus = 'OPEN';
            DECLARE @Det nvarchar(max) = (SELECT @New AS status, @CompletedAtUtc AS completedAt, @Due AS dueAt FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
            EXEC audit.usp_LogEvent @CaseId = @CaseId, @CaseSLAId = @SlaId, @EventType = 'SLA_RESOLUTION_COMPLETED', @EventAtUtc = @CompletedAtUtc,
                 @ActorEmployeeId = @ActorEmployeeId, @Details = @Det;
        END
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_CompleteRes;
        THROW;
    END CATCH
END;
GO
CREATE OR ALTER PROCEDURE sla.usp_CancelCaseSLA
    @CaseId bigint, @CancelledAtUtc datetime2(0), @ActorEmployeeId int = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_CancelSLA; END
        DECLARE @SlaId bigint, @n int;
        SELECT @SlaId = CaseSLAId FROM sla.CaseSLAs WITH (UPDLOCK, ROWLOCK) WHERE CaseId = @CaseId;
        IF @SlaId IS NOT NULL
        BEGIN
            EXEC sla.usp_EvaluateCaseSLABreaches @CaseSLAId = @SlaId, @AsOfUtc = @CancelledAtUtc, @BreachesRecorded = @n OUTPUT;
            UPDATE sla.CaseSLAs SET FirstResponseStatus = 'NOT_APPLICABLE' WHERE CaseSLAId = @SlaId AND FirstResponseStatus = 'PENDING';
            UPDATE sla.CaseSLAs SET ResolutionStatus = 'NOT_APPLICABLE' WHERE CaseSLAId = @SlaId AND ResolutionStatus = 'PENDING';
            UPDATE sla.CaseSLABreaches SET BreachStatus = 'CLOSED_ON_CANCELLATION', ClosedAt = @CancelledAtUtc
            WHERE CaseSLAId = @SlaId AND BreachStatus = 'OPEN';
            EXEC audit.usp_LogEvent @CaseId = @CaseId, @CaseSLAId = @SlaId, @EventType = 'SLA_CANCELLED', @EventAtUtc = @CancelledAtUtc, @ActorEmployeeId = @ActorEmployeeId;
        END
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_CancelSLA;
        THROW;
    END CATCH
END;
GO
