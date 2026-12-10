-- Error ranges: 507xx incidents. See docs/ERROR_CODES.md.
CREATE OR ALTER PROCEDURE inc.usp_CreateIncident
    @CategoryCode varchar(30), @Title nvarchar(200), @Description nvarchar(max) = NULL, @Severity varchar(10),
    @MerchantId int = NULL, @DeliveryId bigint = NULL, @OccurredAtUtc datetime2(0), @ReportedAtUtc datetime2(0) = NULL, @IncidentId bigint = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @ReportedAtUtc IS NULL SET @ReportedAtUtc = sla.fn_NowUtc();
    DECLARE @CatId int = (SELECT IncidentCategoryId FROM inc.IncidentCategories WHERE CategoryCode = @CategoryCode);
    IF @CatId IS NULL THROW 50701, N'Incident category not found.', 1;
    IF @Title IS NULL OR LEN(LTRIM(RTRIM(@Title))) = 0 THROW 50702, N'An incident title is required.', 1;
    IF @ReportedAtUtc < @OccurredAtUtc THROW 50703, N'Reported time cannot precede the occurrence time.', 1;
    DECLARE @Num varchar(30) = CONCAT('INC-', RIGHT(CONCAT('000000', CAST(NEXT VALUE FOR inc.IncidentNumberSeq AS varchar(20))), 6));
    INSERT inc.Incidents (IncidentNumber, IncidentCategoryId, Title, Description, Severity, MerchantId, DeliveryId, OccurredAt, ReportedAt)
    VALUES (@Num, @CatId, @Title, @Description, @Severity, @MerchantId, @DeliveryId, @OccurredAtUtc, @ReportedAtUtc);
    SET @IncidentId = SCOPE_IDENTITY();
END;
GO
-- A single incident may affect many cases. Errors: 50711 incident not found | 50712 case not found | 50713 already linked
CREATE OR ALTER PROCEDURE inc.usp_LinkIncidentCase @IncidentId bigint, @CaseId bigint, @AtUtc datetime2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AtUtc IS NULL SET @AtUtc = sla.fn_NowUtc();
    IF NOT EXISTS (SELECT 1 FROM inc.Incidents WHERE IncidentId = @IncidentId) THROW 50711, N'Incident not found.', 1;
    IF NOT EXISTS (SELECT 1 FROM crm.ServiceCases WHERE CaseId = @CaseId) THROW 50712, N'Case not found.', 1;
    IF EXISTS (SELECT 1 FROM inc.IncidentCases WHERE IncidentId = @IncidentId AND CaseId = @CaseId) THROW 50713, N'Case is already linked to this incident.', 1;
    INSERT inc.IncidentCases (IncidentId, CaseId, LinkedAt) VALUES (@IncidentId, @CaseId, @AtUtc);
    EXEC audit.usp_LogEvent @CaseId = @CaseId, @EventType = 'INCIDENT_LINKED', @EventAtUtc = @AtUtc, @Details = @IncidentId;
END;
GO
-- Errors: 50721 incident not found | 50722 incident closed | 50723 an open investigation already exists | 50724 lead invalid
CREATE OR ALTER PROCEDURE inc.usp_StartInvestigation @IncidentId bigint, @LeadEmployeeId int, @StartedAtUtc datetime2(0) = NULL, @InvestigationId bigint = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @StartedAtUtc IS NULL SET @StartedAtUtc = sla.fn_NowUtc();
    DECLARE @St varchar(15) = (SELECT IncidentStatus FROM inc.Incidents WHERE IncidentId = @IncidentId);
    IF @St IS NULL THROW 50721, N'Incident not found.', 1;
    IF @St = 'CLOSED' THROW 50722, N'Incident is closed.', 1;
    IF EXISTS (SELECT 1 FROM inc.Investigations WHERE IncidentId = @IncidentId AND CompletedAt IS NULL) THROW 50723, N'An open investigation already exists.', 1;
    IF NOT EXISTS (SELECT 1 FROM ops.Employees WHERE EmployeeId = @LeadEmployeeId AND IsActive = 1) THROW 50724, N'Investigation lead not found or inactive.', 1;
    BEGIN TRY
        BEGIN TRAN;
        INSERT inc.Investigations (IncidentId, LeadEmployeeId, StartedAt) VALUES (@IncidentId, @LeadEmployeeId, @StartedAtUtc);
        SET @InvestigationId = SCOPE_IDENTITY();
        UPDATE inc.Incidents SET IncidentStatus = 'INVESTIGATING' WHERE IncidentId = @IncidentId AND IncidentStatus = 'OPEN';
        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO
-- Errors: 50731 investigation not found | 50732 findings required | 50733 already completed
CREATE OR ALTER PROCEDURE inc.usp_CompleteInvestigation @InvestigationId bigint, @Findings nvarchar(max), @Evidence nvarchar(max) = NULL, @CompletedAtUtc datetime2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @CompletedAtUtc IS NULL SET @CompletedAtUtc = sla.fn_NowUtc();
    DECLARE @Done datetime2(0), @Found bit = 0;
    SELECT @Found = 1, @Done = CompletedAt FROM inc.Investigations WHERE InvestigationId = @InvestigationId;
    IF @Found = 0 THROW 50731, N'Investigation not found.', 1;
    IF @Done IS NOT NULL THROW 50733, N'Investigation is already completed.', 1;
    IF @Findings IS NULL OR LEN(LTRIM(RTRIM(@Findings))) = 0 THROW 50732, N'Findings are required.', 1;
    UPDATE inc.Investigations SET CompletedAt = @CompletedAtUtc, Findings = @Findings, Evidence = @Evidence WHERE InvestigationId = @InvestigationId;
END;
GO
-- The primary root cause requires a completed investigation. Errors: 50741 incident not found/closed | 50742 root cause invalid | 50743 no completed investigation
CREATE OR ALTER PROCEDURE inc.usp_SetPrimaryRootCause @IncidentId bigint, @RootCauseCode varchar(30)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @St varchar(15) = (SELECT IncidentStatus FROM inc.Incidents WHERE IncidentId = @IncidentId);
    IF @St IS NULL OR @St = 'CLOSED' THROW 50741, N'Incident not found or already closed.', 1;
    DECLARE @Rc int = (SELECT RootCauseId FROM inc.RootCauses WHERE RootCauseCode = @RootCauseCode AND IsActive = 1);
    IF @Rc IS NULL THROW 50742, N'Root cause not found or inactive.', 1;
    IF NOT EXISTS (SELECT 1 FROM inc.Investigations WHERE IncidentId = @IncidentId AND CompletedAt IS NOT NULL) THROW 50743, N'A completed investigation is required before setting the root cause.', 1;
    UPDATE inc.Incidents SET PrimaryRootCauseId = @Rc, IncidentStatus = 'RCA_COMPLETE' WHERE IncidentId = @IncidentId;
END;
GO
-- Errors: 50751 factor invalid | 50752 factor already recorded | 50753 incident not found/closed
CREATE OR ALTER PROCEDURE inc.usp_AddContributingFactor @IncidentId bigint, @FactorCode varchar(30), @Notes nvarchar(500) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @St varchar(15) = (SELECT IncidentStatus FROM inc.Incidents WHERE IncidentId = @IncidentId);
    IF @St IS NULL OR @St = 'CLOSED' THROW 50753, N'Incident not found or already closed.', 1;
    DECLARE @F int = (SELECT FactorId FROM inc.ContributingFactors WHERE FactorCode = @FactorCode AND IsActive = 1);
    IF @F IS NULL THROW 50751, N'Contributing factor not found or inactive.', 1;
    IF EXISTS (SELECT 1 FROM inc.IncidentContributingFactors WHERE IncidentId = @IncidentId AND FactorId = @F) THROW 50752, N'Factor already recorded for this incident.', 1;
    INSERT inc.IncidentContributingFactors (IncidentId, FactorId, Notes) VALUES (@IncidentId, @F, @Notes);
END;
GO
-- Errors: 50761 incident not found/closed | 50762 owner invalid | 50763 description required | 50764 invalid type
CREATE OR ALTER PROCEDURE inc.usp_CreateIncidentAction
    @IncidentId bigint, @ActionType varchar(10), @Description nvarchar(1000), @OwnerEmployeeId int, @DueDate date, @ActionId bigint = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @St varchar(15) = (SELECT IncidentStatus FROM inc.Incidents WHERE IncidentId = @IncidentId);
    IF @St IS NULL OR @St = 'CLOSED' THROW 50761, N'Incident not found or already closed.', 1;
    IF NOT EXISTS (SELECT 1 FROM ops.Employees WHERE EmployeeId = @OwnerEmployeeId AND IsActive = 1) THROW 50762, N'Action owner not found or inactive.', 1;
    IF @Description IS NULL OR LEN(LTRIM(RTRIM(@Description))) = 0 THROW 50763, N'An action description is required.', 1;
    IF @ActionType NOT IN ('CORRECTIVE','PREVENTIVE') THROW 50764, N'Invalid action type.', 1;
    INSERT inc.IncidentActions (IncidentId, ActionType, Description, OwnerEmployeeId, DueDate) VALUES (@IncidentId, @ActionType, @Description, @OwnerEmployeeId, @DueDate);
    SET @ActionId = SCOPE_IDENTITY();
END;
GO
-- Errors: 50771 action not found | 50772 action already completed or cancelled
CREATE OR ALTER PROCEDURE inc.usp_CompleteIncidentAction @ActionId bigint, @CompletedAtUtc datetime2(0) = NULL, @CompletionNote nvarchar(500) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @CompletedAtUtc IS NULL SET @CompletedAtUtc = sla.fn_NowUtc();
    DECLARE @St varchar(12) = (SELECT ActionStatus FROM inc.IncidentActions WHERE ActionId = @ActionId);
    IF @St IS NULL THROW 50771, N'Action not found.', 1;
    IF @St IN ('COMPLETED','CANCELLED') THROW 50772, N'Action is already completed or cancelled.', 1;
    UPDATE inc.IncidentActions SET ActionStatus = 'COMPLETED', CompletedAt = @CompletedAtUtc, CompletionNote = @CompletionNote WHERE ActionId = @ActionId;
END;
GO
-- Errors: 50781 not found | 50782 already closed | 50783 no primary root cause | 50784 no corrective action | 50785 open actions remain
CREATE OR ALTER PROCEDURE inc.usp_CloseIncident @IncidentId bigint, @ClosedAtUtc datetime2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @ClosedAtUtc IS NULL SET @ClosedAtUtc = sla.fn_NowUtc();
    DECLARE @St varchar(15), @Rc int, @Found bit = 0;
    SELECT @Found = 1, @St = IncidentStatus, @Rc = PrimaryRootCauseId FROM inc.Incidents WHERE IncidentId = @IncidentId;
    IF @Found = 0 THROW 50781, N'Incident not found.', 1;
    IF @St = 'CLOSED' THROW 50782, N'Incident is already closed.', 1;
    IF @Rc IS NULL THROW 50783, N'A primary root cause is required before closure.', 1;
    IF NOT EXISTS (SELECT 1 FROM inc.IncidentActions WHERE IncidentId = @IncidentId AND ActionType = 'CORRECTIVE' AND ActionStatus <> 'CANCELLED')
        THROW 50784, N'At least one corrective action is required before closure.', 1;
    IF EXISTS (SELECT 1 FROM inc.IncidentActions WHERE IncidentId = @IncidentId AND ActionStatus IN ('OPEN','IN_PROGRESS'))
        THROW 50785, N'All actions must be completed or cancelled before closure.', 1;
    UPDATE inc.Incidents SET IncidentStatus = 'CLOSED', ClosedAt = @ClosedAtUtc WHERE IncidentId = @IncidentId;
END;
GO
