-- Test support objects. Deploy to DEVELOPMENT databases only.
IF SCHEMA_ID(N'test') IS NULL EXEC (N'CREATE SCHEMA test');
GO
IF OBJECT_ID(N'test.RunResults', N'U') IS NULL
CREATE TABLE test.RunResults (
    ResultId   bigint IDENTITY(1,1) CONSTRAINT PK_RunResults PRIMARY KEY,
    GroupCode  varchar(20)   NOT NULL,
    ScenarioId varchar(20)   NOT NULL,
    Description nvarchar(300) NOT NULL,
    Expected   nvarchar(1000) NOT NULL,
    Actual     nvarchar(1000) NULL,
    Result     varchar(4)    NOT NULL,
    ExecutedAt datetime2(3)  NOT NULL CONSTRAINT DF_RunResults_At DEFAULT (SYSUTCDATETIME())
);
GO
CREATE OR ALTER VIEW test.vw_LatestResults AS
SELECT r.GroupCode, r.ScenarioId, r.Description, r.Expected, r.Actual, r.Result, r.ExecutedAt
FROM test.RunResults r
WHERE r.ResultId = (SELECT MAX(r2.ResultId) FROM test.RunResults r2 WHERE r2.GroupCode = r.GroupCode AND r2.ScenarioId = r.ScenarioId);
GO
CREATE OR ALTER VIEW test.vw_GroupSummary AS
SELECT GroupCode, COUNT(*) AS Scenarios, SUM(CASE WHEN Result = 'PASS' THEN 1 ELSE 0 END) AS Passed,
       SUM(CASE WHEN Result = 'FAIL' THEN 1 ELSE 0 END) AS Failed, MAX(ExecutedAt) AS LastRun
FROM test.vw_LatestResults GROUP BY GroupCode;
GO
CREATE OR ALTER PROCEDURE test.usp_NewCase
    @CreatedAtUtc datetime2(0), @PriorityCode varchar(20) = 'MEDIUM', @FirstResponseAtUtc datetime2(0) = NULL, @AssignSla bit = 1,
    @CaseId bigint OUTPUT, @CaseSLAId bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Cust int = (SELECT CustomerId FROM crm.Customers WHERE CustomerNumber = 'CUST-0001');
    DECLARE @Agent int = (SELECT EmployeeId FROM ops.Employees WHERE EmployeeNumber = 'EMP-0001');
    EXEC crm.usp_CreateServiceCase @CustomerId = @Cust, @CategoryCode = 'DELAYED_ORDER', @PriorityCode = @PriorityCode, @Subject = N'Order delayed',
         @Description = N'Test case', @CreatedByEmployeeId = @Agent, @CreatedAtUtc = @CreatedAtUtc, @AssignSla = @AssignSla,
         @CaseId = @CaseId OUTPUT, @CaseSLAId = @CaseSLAId OUTPUT;
    IF @FirstResponseAtUtc IS NOT NULL
        EXEC comm.usp_RecordCommunication @CaseId = @CaseId, @ChannelCode = 'EMAIL', @TypeCode = 'RESPONSE', @Direction = 'OUT', @EmployeeId = @Agent,
             @Body = N'We are looking into your delivery issue now.', @OccurredAtUtc = @FirstResponseAtUtc, @AsOfUtc = @FirstResponseAtUtc;
END;
GO
-- Requests a pause and optionally approves/rejects/resumes it, all as-of explicit instants (deterministic).
CREATE OR ALTER PROCEDURE test.usp_MakePause
    @CaseSLAId bigint, @StartUtc datetime2(0), @Decision varchar(10), @DecisionAsOfUtc datetime2(0), @ResumeAtUtc datetime2(0) = NULL,
    @PauseId bigint OUTPUT, @Scope varchar(15) = 'RESOLUTION'
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Agent int = (SELECT EmployeeId FROM ops.Employees WHERE EmployeeNumber = 'EMP-0001');
    DECLARE @Lead int = (SELECT EmployeeId FROM ops.Employees WHERE EmployeeNumber = 'EMP-0003');
    EXEC sla.usp_RequestCaseSLAPause @CaseSLAId = @CaseSLAId, @PauseStartAtUtc = @StartUtc, @Reason = N'Awaiting customer information',
         @RequestedByEmployeeId = @Agent, @PauseScope = @Scope, @AsOfUtc = @DecisionAsOfUtc, @PauseId = @PauseId OUTPUT;
    IF @Decision = 'APPROVED'
        EXEC sla.usp_ApproveCaseSLAPause @PauseId = @PauseId, @ApprovedByEmployeeId = @Lead, @DecisionNote = N'Approved', @AsOfUtc = @DecisionAsOfUtc;
    IF @Decision = 'REJECTED'
        EXEC sla.usp_RejectCaseSLAPause @PauseId = @PauseId, @RejectedByEmployeeId = @Lead, @DecisionNote = N'Not justified', @AsOfUtc = @DecisionAsOfUtc;
    IF @Decision = 'APPROVED' AND @ResumeAtUtc IS NOT NULL
        EXEC sla.usp_ResumeCaseSLAPause @PauseId = @PauseId, @ResumedByEmployeeId = @Lead, @ResumedAtUtc = @ResumeAtUtc, @AsOfUtc = @ResumeAtUtc;
END;
GO
