IF OBJECT_ID(N'audit.CaseEvents', N'U') IS NULL
CREATE TABLE audit.CaseEvents (
    EventId         bigint IDENTITY(1,1) CONSTRAINT PK_CaseEvents PRIMARY KEY,
    CaseId          bigint NOT NULL CONSTRAINT FK_CE_Case REFERENCES crm.ServiceCases(CaseId),
    CaseSLAId       bigint NULL CONSTRAINT FK_CE_CaseSLA REFERENCES sla.CaseSLAs(CaseSLAId),
    EventType       varchar(50) NOT NULL,
    EventAt         datetime2(0) NOT NULL,          -- business time of the event (UTC)
    LoggedAt        datetime2(3) NOT NULL CONSTRAINT DF_CE_Logged DEFAULT (SYSUTCDATETIME()),
    ActorEmployeeId int NULL CONSTRAINT FK_CE_Actor REFERENCES ops.Employees(EmployeeId),
    Details         nvarchar(max) NULL
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_CaseEvents_Case' AND object_id = OBJECT_ID(N'audit.CaseEvents'))
    CREATE INDEX IX_CaseEvents_Case ON audit.CaseEvents (CaseId, EventAt) INCLUDE (EventType);
GO
-- ===== inc: incidents & root cause =====
IF OBJECT_ID(N'inc.IncidentCategories', N'U') IS NULL
CREATE TABLE inc.IncidentCategories (
    IncidentCategoryId int IDENTITY(1,1) CONSTRAINT PK_IncCat PRIMARY KEY,
    CategoryCode varchar(30) NOT NULL CONSTRAINT UQ_IncCat_Code UNIQUE,
    CategoryName nvarchar(100) NOT NULL
);
GO
IF OBJECT_ID(N'inc.RootCauses', N'U') IS NULL
CREATE TABLE inc.RootCauses (
    RootCauseId   int IDENTITY(1,1) CONSTRAINT PK_RootCauses PRIMARY KEY,
    RootCauseCode varchar(30) NOT NULL CONSTRAINT UQ_RootCauses_Code UNIQUE,
    RootCauseName nvarchar(150) NOT NULL,
    IsActive bit NOT NULL CONSTRAINT DF_RC_Active DEFAULT (1)
);
GO
IF OBJECT_ID(N'inc.ContributingFactors', N'U') IS NULL
CREATE TABLE inc.ContributingFactors (
    FactorId   int IDENTITY(1,1) CONSTRAINT PK_ContribFactors PRIMARY KEY,
    FactorCode varchar(30) NOT NULL CONSTRAINT UQ_CF_Code UNIQUE,
    FactorName nvarchar(150) NOT NULL,
    IsActive bit NOT NULL CONSTRAINT DF_CF_Active DEFAULT (1)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.sequences WHERE name = N'IncidentNumberSeq' AND schema_id = SCHEMA_ID(N'inc'))
CREATE SEQUENCE inc.IncidentNumberSeq AS bigint START WITH 1 INCREMENT BY 1;
GO
-- ===== logi: deliveries (before incidents, which may reference them) =====
IF OBJECT_ID(N'logi.Deliveries', N'U') IS NULL
CREATE TABLE logi.Deliveries (
    DeliveryId     bigint IDENTITY(1,1) CONSTRAINT PK_Deliveries PRIMARY KEY,
    OrderId        bigint NOT NULL CONSTRAINT UQ_Deliveries_Order UNIQUE CONSTRAINT FK_Deliveries_Orders REFERENCES logi.Orders(OrderId),
    DeliveryStatus varchar(20) NOT NULL CONSTRAINT DF_Deliveries_Status DEFAULT ('PENDING')
        CONSTRAINT CK_Deliveries_Status CHECK (DeliveryStatus IN ('PENDING','ASSIGNED','OUT_FOR_DELIVERY','DELIVERED','FAILED','RETURNED')),
    PromisedAt     datetime2(0) NOT NULL,
    DeliveredAt    datetime2(0) NULL,
    AttemptCount   int NOT NULL CONSTRAINT DF_Deliveries_Attempts DEFAULT (0),
    FailureReason  nvarchar(500) NULL,
    CreatedAt      datetime2(3) NOT NULL CONSTRAINT DF_Deliveries_Created DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT CK_Deliveries_Delivered CHECK ((CASE WHEN DeliveryStatus = 'DELIVERED' THEN 1 ELSE 0 END) = (CASE WHEN DeliveredAt IS NOT NULL THEN 1 ELSE 0 END))
);
GO
IF OBJECT_ID(N'logi.DeliveryAssignments', N'U') IS NULL
CREATE TABLE logi.DeliveryAssignments (
    DeliveryAssignmentId bigint IDENTITY(1,1) CONSTRAINT PK_DeliveryAssignments PRIMARY KEY,
    DeliveryId       bigint NOT NULL CONSTRAINT FK_DA_Delivery REFERENCES logi.Deliveries(DeliveryId),
    DriverEmployeeId int NOT NULL CONSTRAINT FK_DA_Driver REFERENCES ops.Employees(EmployeeId),
    AssignedAt       datetime2(0) NOT NULL,
    UnassignedAt     datetime2(0) NULL,
    CONSTRAINT CK_DA_Period CHECK (UnassignedAt IS NULL OR UnassignedAt >= AssignedAt)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_DA_Current' AND object_id = OBJECT_ID(N'logi.DeliveryAssignments'))
    CREATE UNIQUE INDEX UX_DA_Current ON logi.DeliveryAssignments (DeliveryId) WHERE UnassignedAt IS NULL;
GO
IF OBJECT_ID(N'logi.DeliveryEvents', N'U') IS NULL
CREATE TABLE logi.DeliveryEvents (
    DeliveryEventId bigint IDENTITY(1,1) CONSTRAINT PK_DeliveryEvents PRIMARY KEY,
    DeliveryId      bigint NOT NULL CONSTRAINT FK_DE_Delivery REFERENCES logi.Deliveries(DeliveryId),
    EventType       varchar(20) NOT NULL CONSTRAINT CK_DE_Type CHECK (EventType IN ('ASSIGNED','OUT_FOR_DELIVERY','DELIVERED','FAILED','RETURNED')),
    EventAt         datetime2(0) NOT NULL,
    Notes           nvarchar(500) NULL,
    RecordedByEmployeeId int NULL CONSTRAINT FK_DE_By REFERENCES ops.Employees(EmployeeId)
);
GO
-- ===== inc: incidents =====
IF OBJECT_ID(N'inc.Incidents', N'U') IS NULL
CREATE TABLE inc.Incidents (
    IncidentId         bigint IDENTITY(1,1) CONSTRAINT PK_Incidents PRIMARY KEY,
    IncidentNumber     varchar(30) NOT NULL CONSTRAINT UQ_Incidents_Number UNIQUE,
    IncidentCategoryId int NOT NULL CONSTRAINT FK_Inc_Cat REFERENCES inc.IncidentCategories(IncidentCategoryId),
    Title              nvarchar(200) NOT NULL,
    Description        nvarchar(max) NULL,
    Severity           varchar(10) NOT NULL CONSTRAINT CK_Inc_Sev CHECK (Severity IN ('LOW','MEDIUM','HIGH','CRITICAL')),
    MerchantId         int NULL CONSTRAINT FK_Inc_Merchant REFERENCES logi.Merchants(MerchantId),
    DeliveryId         bigint NULL CONSTRAINT FK_Inc_Delivery REFERENCES logi.Deliveries(DeliveryId),
    OccurredAt         datetime2(0) NOT NULL,
    ReportedAt         datetime2(0) NOT NULL,
    IncidentStatus     varchar(15) NOT NULL CONSTRAINT DF_Inc_Status DEFAULT ('OPEN')
        CONSTRAINT CK_Inc_Status CHECK (IncidentStatus IN ('OPEN','INVESTIGATING','RCA_COMPLETE','CLOSED')),
    PrimaryRootCauseId int NULL CONSTRAINT FK_Inc_RC REFERENCES inc.RootCauses(RootCauseId),
    ClosedAt           datetime2(0) NULL,
    CONSTRAINT CK_Inc_Dates CHECK (ReportedAt >= OccurredAt),
    CONSTRAINT CK_Inc_Closed CHECK ((CASE WHEN IncidentStatus = 'CLOSED' THEN 1 ELSE 0 END) = (CASE WHEN ClosedAt IS NOT NULL THEN 1 ELSE 0 END))
);
GO
IF OBJECT_ID(N'inc.IncidentCases', N'U') IS NULL
CREATE TABLE inc.IncidentCases (
    IncidentId bigint NOT NULL CONSTRAINT FK_IC_Inc REFERENCES inc.Incidents(IncidentId),
    CaseId     bigint NOT NULL CONSTRAINT FK_IC_Case REFERENCES crm.ServiceCases(CaseId),
    LinkedAt   datetime2(0) NOT NULL,
    CONSTRAINT PK_IncidentCases PRIMARY KEY (IncidentId, CaseId)
);
GO
IF OBJECT_ID(N'inc.IncidentContributingFactors', N'U') IS NULL
CREATE TABLE inc.IncidentContributingFactors (
    IncidentId bigint NOT NULL CONSTRAINT FK_ICF_Inc REFERENCES inc.Incidents(IncidentId),
    FactorId   int NOT NULL CONSTRAINT FK_ICF_Factor REFERENCES inc.ContributingFactors(FactorId),
    Notes      nvarchar(500) NULL,
    CONSTRAINT PK_ICF PRIMARY KEY (IncidentId, FactorId)
);
GO
IF OBJECT_ID(N'inc.Investigations', N'U') IS NULL
CREATE TABLE inc.Investigations (
    InvestigationId bigint IDENTITY(1,1) CONSTRAINT PK_Investigations PRIMARY KEY,
    IncidentId      bigint NOT NULL CONSTRAINT FK_Inv_Inc REFERENCES inc.Incidents(IncidentId),
    LeadEmployeeId  int NOT NULL CONSTRAINT FK_Inv_Lead REFERENCES ops.Employees(EmployeeId),
    StartedAt       datetime2(0) NOT NULL,
    CompletedAt     datetime2(0) NULL,
    Evidence        nvarchar(max) NULL,
    Findings        nvarchar(max) NULL,
    CONSTRAINT CK_Inv_Dates CHECK (CompletedAt IS NULL OR CompletedAt >= StartedAt)
);
GO
-- Corrective AND preventive actions share one table (ActionType) to avoid near-duplicate tables.
IF OBJECT_ID(N'inc.IncidentActions', N'U') IS NULL
CREATE TABLE inc.IncidentActions (
    ActionId        bigint IDENTITY(1,1) CONSTRAINT PK_IncidentActions PRIMARY KEY,
    IncidentId      bigint NOT NULL CONSTRAINT FK_IA_Inc REFERENCES inc.Incidents(IncidentId),
    ActionType      varchar(10) NOT NULL CONSTRAINT CK_IA_Type CHECK (ActionType IN ('CORRECTIVE','PREVENTIVE')),
    Description     nvarchar(1000) NOT NULL,
    OwnerEmployeeId int NOT NULL CONSTRAINT FK_IA_Owner REFERENCES ops.Employees(EmployeeId),
    DueDate         date NOT NULL,
    ActionStatus    varchar(12) NOT NULL CONSTRAINT DF_IA_Status DEFAULT ('OPEN')
        CONSTRAINT CK_IA_Status CHECK (ActionStatus IN ('OPEN','IN_PROGRESS','COMPLETED','CANCELLED')),
    CompletedAt     datetime2(0) NULL,
    CompletionNote  nvarchar(500) NULL,
    CONSTRAINT CK_IA_Completed CHECK ((CASE WHEN ActionStatus = 'COMPLETED' THEN 1 ELSE 0 END) = (CASE WHEN CompletedAt IS NOT NULL THEN 1 ELSE 0 END))
);
GO
