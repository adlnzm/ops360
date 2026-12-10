-- ===================== Case creation =====================
-- Errors: 50501 customer | 50502 category | 50503 priority | 50504 subject required | 50505 created in future | 50506 order/customer mismatch
-- @CreatedAtUtc NULL = now. Supplying it is for imports/back-dating; the SLA clock starts at this value.
CREATE OR ALTER PROCEDURE crm.usp_CreateServiceCase
    @CustomerId int, @CategoryCode varchar(30), @PriorityCode varchar(20), @Subject nvarchar(200), @Description nvarchar(max) = NULL,
    @OrderId bigint = NULL, @CreatedByEmployeeId int = NULL, @CreatedAtUtc datetime2(0) = NULL, @AssignSla bit = 1,
    @CaseId bigint = NULL OUTPUT, @CaseSLAId bigint = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @CreatedAtUtc IS NULL SET @CreatedAtUtc = sla.fn_NowUtc();
    ELSE IF @CreatedAtUtc > sla.fn_NowUtc() THROW 50505, N'Case creation time cannot be in the future.', 1;
    SET @CaseId = NULL; SET @CaseSLAId = NULL;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_CreateCase; END
        DECLARE @CategoryId int, @PriorityId tinyint;
        SELECT @CategoryId = CategoryId FROM crm.CaseCategories WHERE CategoryCode = @CategoryCode AND IsActive = 1;
        SELECT @PriorityId = PriorityId FROM crm.CasePriorities WHERE PriorityCode = @PriorityCode;
        IF NOT EXISTS (SELECT 1 FROM crm.Customers WHERE CustomerId = @CustomerId) THROW 50501, N'Customer not found.', 1;
        IF @CategoryId IS NULL THROW 50502, N'Category not found or inactive.', 1;
        IF @PriorityId IS NULL THROW 50503, N'Priority not found.', 1;
        IF @Subject IS NULL OR LEN(LTRIM(RTRIM(@Subject))) = 0 THROW 50504, N'A subject is required.', 1;
        IF @OrderId IS NOT NULL AND NOT EXISTS (SELECT 1 FROM logi.Orders WHERE OrderId = @OrderId AND CustomerId = @CustomerId)
            THROW 50506, N'Order does not exist or belongs to a different customer.', 1;

        DECLARE @Num varchar(30) = CONCAT('SO-', RIGHT(CONCAT('000000', CAST(NEXT VALUE FOR crm.CaseNumberSeq AS varchar(20))), 6));
        INSERT crm.ServiceCases (CaseNumber, CustomerId, OrderId, CategoryId, PriorityId, StatusId, Subject, Description, CreatedAt)
        VALUES (@Num, @CustomerId, @OrderId, @CategoryId, @PriorityId, 1, @Subject, @Description, @CreatedAtUtc);
        SET @CaseId = SCOPE_IDENTITY();
        INSERT crm.CaseStatusHistory (CaseId, FromStatusId, ToStatusId, ChangedAt, ChangedByEmployeeId, Note)
        VALUES (@CaseId, NULL, 1, @CreatedAtUtc, @CreatedByEmployeeId, N'Case created');
        EXEC audit.usp_LogEvent @CaseId = @CaseId, @EventType = 'CASE_CREATED', @EventAtUtc = @CreatedAtUtc, @ActorEmployeeId = @CreatedByEmployeeId, @Details = @Num;
        IF @AssignSla = 1
            EXEC sla.usp_AssignInitialCaseSLA @CaseId = @CaseId, @AssignedByEmployeeId = @CreatedByEmployeeId, @AsOfUtc = @CreatedAtUtc, @CaseSLAId = @CaseSLAId OUTPUT;
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_CreateCase;
        THROW;
    END CATCH
END;
GO
-- ===================== Status transitions =====================
-- Errors: 50511 transition not allowed/unknown status | 50512 resolution summary required | 50513 cancellation reason required
--         50514 case not found | 50515 transition before case creation | 50516 transition in the future
CREATE OR ALTER PROCEDURE crm.usp_TransitionCaseStatus
    @CaseId bigint, @ToStatusCode varchar(20), @ChangedByEmployeeId int = NULL, @Note nvarchar(1000) = NULL, @AtUtc datetime2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AtUtc IS NULL SET @AtUtc = sla.fn_NowUtc();
    ELSE IF @AtUtc > sla.fn_NowUtc() THROW 50516, N'Transition time cannot be in the future.', 1;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_TransCase; END
        DECLARE @From tinyint, @To tinyint, @Created datetime2(0);
        SELECT @From = StatusId, @Created = CreatedAt FROM crm.ServiceCases WITH (UPDLOCK, ROWLOCK) WHERE CaseId = @CaseId;
        IF @From IS NULL THROW 50514, N'Case not found.', 1;
        SELECT @To = StatusId FROM crm.CaseStatuses WHERE StatusCode = @ToStatusCode;
        IF @To IS NULL OR NOT EXISTS (SELECT 1 FROM crm.CaseStatusTransitions WHERE FromStatusId = @From AND ToStatusId = @To)
            THROW 50511, N'This status transition is not allowed.', 1;
        IF @AtUtc < @Created THROW 50515, N'Transition cannot precede case creation.', 1;
        IF @ToStatusCode = 'RESOLVED' AND (@Note IS NULL OR LEN(LTRIM(RTRIM(@Note))) = 0) THROW 50512, N'A resolution summary is required.', 1;
        IF @ToStatusCode = 'CANCELLED' AND (@Note IS NULL OR LEN(LTRIM(RTRIM(@Note))) = 0) THROW 50513, N'A cancellation reason is required.', 1;

        UPDATE crm.ServiceCases
        SET StatusId = @To,
            ResolvedAt = CASE WHEN @ToStatusCode = 'RESOLVED' THEN @AtUtc WHEN @ToStatusCode = 'REOPENED' THEN NULL ELSE ResolvedAt END,
            ResolutionSummary = CASE WHEN @ToStatusCode = 'RESOLVED' THEN @Note ELSE ResolutionSummary END,
            ClosedAt = CASE WHEN @ToStatusCode = 'CLOSED' THEN @AtUtc ELSE ClosedAt END,
            CancelledAt = CASE WHEN @ToStatusCode = 'CANCELLED' THEN @AtUtc ELSE CancelledAt END,
            CancellationReason = CASE WHEN @ToStatusCode = 'CANCELLED' THEN @Note ELSE CancellationReason END,
            ReopenCount = ReopenCount + CASE WHEN @ToStatusCode = 'REOPENED' THEN 1 ELSE 0 END
        WHERE CaseId = @CaseId;
        INSERT crm.CaseStatusHistory (CaseId, FromStatusId, ToStatusId, ChangedAt, ChangedByEmployeeId, Note)
        VALUES (@CaseId, @From, @To, @AtUtc, @ChangedByEmployeeId, @Note);

        IF @ToStatusCode = 'RESOLVED'  EXEC sla.usp_CompleteCaseResolution @CaseId = @CaseId, @CompletedAtUtc = @AtUtc, @ActorEmployeeId = @ChangedByEmployeeId;
        IF @ToStatusCode = 'CANCELLED' EXEC sla.usp_CancelCaseSLA @CaseId = @CaseId, @CancelledAtUtc = @AtUtc, @ActorEmployeeId = @ChangedByEmployeeId;
        EXEC audit.usp_LogEvent @CaseId = @CaseId, @EventType = 'CASE_STATUS_CHANGED', @EventAtUtc = @AtUtc, @ActorEmployeeId = @ChangedByEmployeeId, @Details = @ToStatusCode;
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_TransCase;
        THROW;
    END CATCH
END;
GO
-- ===================== Assignment / reassignment / escalation =====================
-- Errors: 50601 case not found | 50602 case resolved/closed/cancelled | 50603 employee invalid | 50604 already assigned to that employee
CREATE OR ALTER PROCEDURE ops.usp_AssignCase
    @CaseId bigint, @EmployeeId int, @AssignedByEmployeeId int = NULL, @Reason nvarchar(300) = NULL, @AtUtc datetime2(0) = NULL, @AssignmentId bigint = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AtUtc IS NULL SET @AtUtc = sla.fn_NowUtc();
    ELSE IF @AtUtc > sla.fn_NowUtc() THROW 50000, N'@AtUtc cannot be in the future.', 1;
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_AssignCase; END
        DECLARE @Terminal bit, @Resolved bit, @Created datetime2(0), @TeamId int, @CurEmp int, @CurId bigint, @CurFrom datetime2(0), @Found bit = 0;
        SELECT @Found = 1, @Terminal = s.IsTerminal, @Resolved = s.IsResolvedState, @Created = c.CreatedAt
        FROM crm.ServiceCases c WITH (UPDLOCK, ROWLOCK) JOIN crm.CaseStatuses s ON s.StatusId = c.StatusId WHERE c.CaseId = @CaseId;
        IF @Found = 0 THROW 50601, N'Case not found.', 1;
        IF @Terminal = 1 OR @Resolved = 1 THROW 50602, N'Resolved, closed or cancelled cases cannot be assigned.', 1;
        SELECT @TeamId = TeamId FROM ops.Employees WHERE EmployeeId = @EmployeeId AND IsActive = 1 AND RoleCode IN ('AGENT','TEAM_LEAD','MANAGER');
        IF NOT EXISTS (SELECT 1 FROM ops.Employees WHERE EmployeeId = @EmployeeId AND IsActive = 1 AND RoleCode IN ('AGENT','TEAM_LEAD','MANAGER'))
            THROW 50603, N'Employee not found, inactive, or not eligible for case work.', 1;
        SELECT @CurId = AssignmentId, @CurEmp = EmployeeId, @CurFrom = AssignedAt FROM ops.CaseAssignments WITH (UPDLOCK) WHERE CaseId = @CaseId AND UnassignedAt IS NULL;
        IF @CurEmp = @EmployeeId THROW 50604, N'The case is already assigned to this employee.', 1;
        IF @AtUtc < ISNULL(@CurFrom, @Created) THROW 50605, N'Assignment time precedes the current assignment or case creation.', 1;

        IF @CurId IS NOT NULL UPDATE ops.CaseAssignments SET UnassignedAt = @AtUtc WHERE AssignmentId = @CurId;
        INSERT ops.CaseAssignments (CaseId, EmployeeId, TeamId, AssignedAt, AssignedByEmployeeId, AssignmentReason)
        VALUES (@CaseId, @EmployeeId, @TeamId, @AtUtc, @AssignedByEmployeeId, @Reason);
        SET @AssignmentId = SCOPE_IDENTITY();
        EXEC audit.usp_LogEvent @CaseId = @CaseId, @EventType = 'CASE_ASSIGNED', @EventAtUtc = @AtUtc, @ActorEmployeeId = @AssignedByEmployeeId, @Details = @Reason;
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_AssignCase;
        THROW;
    END CATCH
END;
GO
-- Errors: 50611 target not TEAM_LEAD/MANAGER | 50612 reason required (plus errors from ops.usp_AssignCase)
CREATE OR ALTER PROCEDURE ops.usp_EscalateCase
    @CaseId bigint, @ToEmployeeId int, @Reason nvarchar(500), @EscalatedByEmployeeId int, @AtUtc datetime2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AtUtc IS NULL SET @AtUtc = sla.fn_NowUtc();
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_Escalate; END
        IF @Reason IS NULL OR LEN(LTRIM(RTRIM(@Reason))) = 0 THROW 50612, N'An escalation reason is required.', 1;
        IF NOT EXISTS (SELECT 1 FROM ops.Employees WHERE EmployeeId = @ToEmployeeId AND IsActive = 1 AND RoleCode IN ('TEAM_LEAD','MANAGER'))
            THROW 50611, N'Escalation target must be an active team lead or manager.', 1;
        DECLARE @From int = (SELECT EmployeeId FROM ops.CaseAssignments WHERE CaseId = @CaseId AND UnassignedAt IS NULL), @Aid bigint;
        EXEC ops.usp_AssignCase @CaseId = @CaseId, @EmployeeId = @ToEmployeeId, @AssignedByEmployeeId = @EscalatedByEmployeeId, @Reason = @Reason, @AtUtc = @AtUtc, @AssignmentId = @Aid OUTPUT;
        INSERT ops.CaseEscalations (CaseId, FromEmployeeId, ToEmployeeId, Reason, EscalatedAt, EscalatedByEmployeeId)
        VALUES (@CaseId, @From, @ToEmployeeId, @Reason, @AtUtc, @EscalatedByEmployeeId);
        EXEC audit.usp_LogEvent @CaseId = @CaseId, @EventType = 'CASE_ESCALATED', @EventAtUtc = @AtUtc, @ActorEmployeeId = @EscalatedByEmployeeId, @Details = @Reason;
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_Escalate;
        THROW;
    END CATCH
END;
GO
