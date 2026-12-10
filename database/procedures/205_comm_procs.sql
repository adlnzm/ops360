-- First-response qualification (rules documented in docs/BUSINESS_RULES.md, section Q).
-- Stores/refreshes a qualification record for a communication. Idempotent.
CREATE OR ALTER PROCEDURE comm.usp_QualifyCommunication
    @CommunicationId bigint, @IsQualifying bit = NULL OUTPUT, @ReasonCode varchar(40) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @Direction varchar(3), @Emp int, @Auto bit, @Outcome varchar(20), @Body nvarchar(max), @IsVoice bit, @CanQ bit, @Found bit = 0;
    SELECT @Found = 1, @Direction = c.Direction, @Emp = c.EmployeeId, @Auto = c.IsAutomated, @Outcome = c.CallOutcome,
           @Body = c.Body, @IsVoice = ch.IsVoice, @CanQ = t.CanQualify
    FROM comm.CaseCommunications c
    JOIN comm.CommunicationChannels ch ON ch.ChannelId = c.ChannelId
    JOIN comm.CommunicationTypes t ON t.TypeId = c.TypeId
    WHERE c.CommunicationId = @CommunicationId;
    IF @Found = 0 THROW 50401, N'Communication not found.', 1;

    SET @ReasonCode = CASE
        WHEN @Direction = 'IN'                                           THEN 'INBOUND'
        WHEN @Auto = 1                                                   THEN 'AUTOMATED'
        WHEN @CanQ = 0                                                   THEN 'INTERNAL_TYPE'
        WHEN @Emp IS NULL                                                THEN 'NO_EMPLOYEE'
        WHEN @IsVoice = 1 AND ISNULL(@Outcome, '') <> 'ANSWERED'         THEN 'UNANSWERED_CALL'
        WHEN @IsVoice = 0 AND LEN(LTRIM(RTRIM(ISNULL(@Body, N'')))) < 10 THEN 'TOO_SHORT'
        ELSE 'QUALIFIES' END;
    SET @IsQualifying = CASE WHEN @ReasonCode = 'QUALIFIES' THEN 1 ELSE 0 END;

    IF EXISTS (SELECT 1 FROM comm.CommunicationQualifications WHERE CommunicationId = @CommunicationId)
        UPDATE comm.CommunicationQualifications SET IsQualifying = @IsQualifying, ReasonCode = @ReasonCode, EvaluatedAt = SYSUTCDATETIME()
        WHERE CommunicationId = @CommunicationId;
    ELSE
        INSERT comm.CommunicationQualifications (CommunicationId, IsQualifying, ReasonCode) VALUES (@CommunicationId, @IsQualifying, @ReasonCode);
END;
GO
CREATE OR ALTER PROCEDURE sla.usp_RecordCaseFirstResponse
    @CommunicationId bigint, @AsOfUtc datetime2(0) = NULL, @Recorded bit = NULL OUTPUT, @ReasonCode varchar(40) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AsOfUtc IS NULL SET @AsOfUtc = sla.fn_NowUtc();
    ELSE IF @AsOfUtc > sla.fn_NowUtc() THROW 50000, N'@AsOfUtc cannot be in the future.', 1;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_FirstResp; END
        DECLARE @CaseId bigint, @Occurred datetime2(0), @Emp int;
        SELECT @CaseId = CaseId, @Occurred = OccurredAt, @Emp = EmployeeId FROM comm.CaseCommunications WHERE CommunicationId = @CommunicationId;
        IF @CaseId IS NULL THROW 50401, N'Communication not found.', 1;

        DECLARE @IsQ bit, @Reason varchar(40);
        EXEC comm.usp_QualifyCommunication @CommunicationId = @CommunicationId, @IsQualifying = @IsQ OUTPUT, @ReasonCode = @Reason OUTPUT;
        SET @Recorded = 0; SET @ReasonCode = @Reason;

        IF @IsQ = 1
        BEGIN
            DECLARE @SlaId bigint, @Status varchar(15), @MetAt datetime2(0), @Start datetime2(0);
            SELECT @SlaId = CaseSLAId, @Status = FirstResponseStatus, @MetAt = FirstResponseMetAt, @Start = SLAStartAt
            FROM sla.CaseSLAs WITH (UPDLOCK, ROWLOCK) WHERE CaseId = @CaseId;

            IF @SlaId IS NULL                                  SET @ReasonCode = 'NO_SLA';
            ELSE IF @Status = 'NOT_APPLICABLE'                 SET @ReasonCode = 'FIRST_RESPONSE_NOT_APPLICABLE';
            ELSE IF @Occurred < @Start                         SET @ReasonCode = 'BEFORE_SLA_START';
            ELSE IF @MetAt IS NOT NULL AND @MetAt <= @Occurred SET @ReasonCode = 'EARLIER_RESPONSE_RETAINED';
            ELSE
            BEGIN
                DECLARE @WasMet bit = CASE WHEN @MetAt IS NULL THEN 0 ELSE 1 END, @Due datetime2(0), @NewStatus varchar(15), @n int;
                IF @Status = 'PENDING'
                    EXEC sla.usp_EvaluateCaseSLABreaches @CaseSLAId = @SlaId, @AsOfUtc = @Occurred, @BreachesRecorded = @n OUTPUT;
                SELECT @Due = FirstResponseDueAt FROM sla.CaseSLAs WHERE CaseSLAId = @SlaId;
                SET @NewStatus = CASE WHEN @Occurred <= @Due THEN 'MET' ELSE 'MET_LATE' END;

                UPDATE sla.CaseSLAs
                SET FirstResponseStatus = @NewStatus, FirstResponseMetAt = @Occurred, FirstResponseCommunicationId = @CommunicationId,
                    IsFirstResponsePaused = 0
                WHERE CaseSLAId = @SlaId;

                IF @NewStatus = 'MET_LATE'
                    UPDATE sla.CaseSLABreaches SET BreachStatus = 'CLOSED_ON_COMPLETION', ClosedAt = @Occurred
                    WHERE CaseSLAId = @SlaId AND BreachType = 'FIRST_RESPONSE' AND BreachStatus = 'OPEN';
                ELSE
                    UPDATE sla.CaseSLABreaches SET BreachStatus = 'VOIDED_BY_CORRECTION', ClosedAt = @Occurred
                    WHERE CaseSLAId = @SlaId AND BreachType = 'FIRST_RESPONSE' AND BreachStatus IN ('OPEN','CLOSED_ON_COMPLETION');

                DECLARE @Det nvarchar(max) = (SELECT @CommunicationId AS communicationId, @NewStatus AS status, @Occurred AS respondedAt, @Due AS dueAt
                                              FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
                DECLARE @EvType varchar(50) = CASE WHEN @WasMet = 0 THEN 'FIRST_RESPONSE_RECORDED' ELSE 'FIRST_RESPONSE_CORRECTED' END;
                EXEC audit.usp_LogEvent @CaseId = @CaseId, @CaseSLAId = @SlaId, @EventType = @EvType, @EventAtUtc = @Occurred, @ActorEmployeeId = @Emp, @Details = @Det;
                SET @Recorded = 1;
                SET @ReasonCode = CASE WHEN @WasMet = 0 THEN 'RECORDED' ELSE 'CORRECTED_TO_EARLIER' END;
            END
        END
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_FirstResp;
        THROW;
    END CATCH
END;
GO
CREATE OR ALTER PROCEDURE comm.usp_RecordCommunication
    @CaseId bigint, @ChannelCode varchar(20), @TypeCode varchar(20), @Direction varchar(3),
    @EmployeeId int = NULL, @IsAutomated bit = 0, @CallOutcome varchar(20) = NULL,
    @Subject nvarchar(200) = NULL, @Body nvarchar(max) = NULL, @OccurredAtUtc datetime2(0) = NULL,
    @ExternalReference varchar(100) = NULL, @AsOfUtc datetime2(0) = NULL,
    @CommunicationId bigint = NULL OUTPUT, @IsDuplicate bit = NULL OUTPUT,
    @QualificationReason varchar(40) = NULL OUTPUT, @FirstResponseRecorded bit = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AsOfUtc IS NULL SET @AsOfUtc = sla.fn_NowUtc();
    ELSE IF @AsOfUtc > sla.fn_NowUtc() THROW 50000, N'@AsOfUtc cannot be in the future.', 1;
    IF @OccurredAtUtc IS NULL SET @OccurredAtUtc = @AsOfUtc;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_RecComm; END
        DECLARE @CaseCreated datetime2(0), @Terminal bit, @ChannelId tinyint, @TypeId tinyint;
        SELECT @CaseCreated = c.CreatedAt, @Terminal = s.IsTerminal
        FROM crm.ServiceCases c JOIN crm.CaseStatuses s ON s.StatusId = c.StatusId WHERE c.CaseId = @CaseId;
        IF @CaseCreated IS NULL THROW 50411, N'Case not found.', 1;
        IF @Terminal = 1 THROW 50412, N'Communications cannot be added to a closed or cancelled case.', 1;
        IF @OccurredAtUtc > @AsOfUtc THROW 50413, N'Communication timestamp cannot be in the future.', 1;
        IF @OccurredAtUtc < @CaseCreated THROW 50415, N'Communication cannot precede case creation.', 1;
        SELECT @ChannelId = ChannelId FROM comm.CommunicationChannels WHERE ChannelCode = @ChannelCode;
        SELECT @TypeId = TypeId FROM comm.CommunicationTypes WHERE TypeCode = @TypeCode;
        IF @ChannelId IS NULL OR @TypeId IS NULL THROW 50414, N'Unknown channel or communication type.', 1;

        SET @CommunicationId = NULL; SET @IsDuplicate = 0; SET @FirstResponseRecorded = 0;
        IF @ExternalReference IS NOT NULL
            SELECT @CommunicationId = CommunicationId FROM comm.CaseCommunications WITH (UPDLOCK, HOLDLOCK)
            WHERE CaseId = @CaseId AND ChannelId = @ChannelId AND ExternalReference = @ExternalReference;
        IF @CommunicationId IS NOT NULL AND @ExternalReference IS NOT NULL
        BEGIN
            SET @IsDuplicate = 1;
            SELECT @QualificationReason = ReasonCode FROM comm.CommunicationQualifications WHERE CommunicationId = @CommunicationId;
        END
        ELSE
        BEGIN
            INSERT comm.CaseCommunications (CaseId, ChannelId, TypeId, Direction, EmployeeId, IsAutomated, CallOutcome, Subject, Body, OccurredAt, ExternalReference)
            VALUES (@CaseId, @ChannelId, @TypeId, @Direction, @EmployeeId, @IsAutomated, @CallOutcome, @Subject, @Body, @OccurredAtUtc, @ExternalReference);
            SET @CommunicationId = SCOPE_IDENTITY();
            EXEC audit.usp_LogEvent @CaseId = @CaseId, @EventType = 'COMMUNICATION_RECORDED', @EventAtUtc = @OccurredAtUtc, @ActorEmployeeId = @EmployeeId,
                 @Details = @ChannelCode;
            EXEC sla.usp_RecordCaseFirstResponse @CommunicationId = @CommunicationId, @AsOfUtc = @AsOfUtc,
                 @Recorded = @FirstResponseRecorded OUTPUT, @ReasonCode = @QualificationReason OUTPUT;
            -- usp_RecordCaseFirstResponse overwrites the reason with its outcome; expose the qualification reason instead.
            SELECT @QualificationReason = ReasonCode FROM comm.CommunicationQualifications WHERE CommunicationId = @CommunicationId;
        END
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_RecComm;
        THROW;
    END CATCH
END;
GO
