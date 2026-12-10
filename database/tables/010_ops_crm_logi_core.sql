-- ===== ops: teams & employees =====
IF OBJECT_ID(N'ops.Teams', N'U') IS NULL
CREATE TABLE ops.Teams (
    TeamId    int IDENTITY(1,1) CONSTRAINT PK_Teams PRIMARY KEY,
    TeamName  nvarchar(100) NOT NULL CONSTRAINT UQ_Teams_TeamName UNIQUE,
    IsActive  bit NOT NULL CONSTRAINT DF_Teams_IsActive DEFAULT (1)
);
GO
IF OBJECT_ID(N'ops.Employees', N'U') IS NULL
CREATE TABLE ops.Employees (
    EmployeeId     int IDENTITY(1,1) CONSTRAINT PK_Employees PRIMARY KEY,
    EmployeeNumber varchar(20)   NOT NULL CONSTRAINT UQ_Employees_Number UNIQUE,
    FullName       nvarchar(150) NOT NULL,
    Email          nvarchar(255) NULL,
    TeamId         int NULL CONSTRAINT FK_Employees_Teams REFERENCES ops.Teams(TeamId),
    RoleCode       varchar(20) NOT NULL CONSTRAINT CK_Employees_Role CHECK (RoleCode IN ('AGENT','TEAM_LEAD','MANAGER','DRIVER','SYSTEM')),
    IsActive       bit NOT NULL CONSTRAINT DF_Employees_IsActive DEFAULT (1),
    CreatedAt      datetime2(3) NOT NULL CONSTRAINT DF_Employees_CreatedAt DEFAULT (SYSUTCDATETIME())
);
GO
-- ===== crm: reference data & customers =====
IF OBJECT_ID(N'crm.CasePriorities', N'U') IS NULL
CREATE TABLE crm.CasePriorities (
    PriorityId   tinyint NOT NULL CONSTRAINT PK_CasePriorities PRIMARY KEY,
    PriorityCode varchar(20) NOT NULL CONSTRAINT UQ_CasePriorities_Code UNIQUE,
    PriorityName nvarchar(50) NOT NULL,
    SortOrder    tinyint NOT NULL
);
GO
IF OBJECT_ID(N'crm.CaseCategories', N'U') IS NULL
CREATE TABLE crm.CaseCategories (
    CategoryId   int IDENTITY(1,1) CONSTRAINT PK_CaseCategories PRIMARY KEY,
    CategoryCode varchar(30) NOT NULL CONSTRAINT UQ_CaseCategories_Code UNIQUE,
    CategoryName nvarchar(100) NOT NULL,
    IsActive     bit NOT NULL CONSTRAINT DF_CaseCategories_IsActive DEFAULT (1)
);
GO
IF OBJECT_ID(N'crm.CaseStatuses', N'U') IS NULL
CREATE TABLE crm.CaseStatuses (
    StatusId        tinyint NOT NULL CONSTRAINT PK_CaseStatuses PRIMARY KEY,
    StatusCode      varchar(20) NOT NULL CONSTRAINT UQ_CaseStatuses_Code UNIQUE,
    StatusName      nvarchar(50) NOT NULL,
    IsTerminal      bit NOT NULL,   -- CLOSED, CANCELLED: no further transitions
    IsResolvedState bit NOT NULL    -- RESOLVED, CLOSED
);
GO
IF OBJECT_ID(N'crm.CaseStatusTransitions', N'U') IS NULL
CREATE TABLE crm.CaseStatusTransitions (
    FromStatusId tinyint NOT NULL CONSTRAINT FK_CST_From REFERENCES crm.CaseStatuses(StatusId),
    ToStatusId   tinyint NOT NULL CONSTRAINT FK_CST_To   REFERENCES crm.CaseStatuses(StatusId),
    CONSTRAINT PK_CaseStatusTransitions PRIMARY KEY (FromStatusId, ToStatusId)
);
GO
IF OBJECT_ID(N'crm.Customers', N'U') IS NULL
CREATE TABLE crm.Customers (
    CustomerId     int IDENTITY(1,1) CONSTRAINT PK_Customers PRIMARY KEY,
    CustomerNumber varchar(20) NOT NULL CONSTRAINT UQ_Customers_Number UNIQUE,
    FullName       nvarchar(150) NOT NULL,
    Phone          varchar(30) NULL,
    Email          nvarchar(255) NULL,
    CreatedAt      datetime2(3) NOT NULL CONSTRAINT DF_Customers_CreatedAt DEFAULT (SYSUTCDATETIME())
);
GO
-- ===== logi: merchants & orders (needed before cases) =====
IF OBJECT_ID(N'logi.Merchants', N'U') IS NULL
CREATE TABLE logi.Merchants (
    MerchantId   int IDENTITY(1,1) CONSTRAINT PK_Merchants PRIMARY KEY,
    MerchantCode varchar(20) NOT NULL CONSTRAINT UQ_Merchants_Code UNIQUE,
    MerchantName nvarchar(150) NOT NULL,
    IsActive     bit NOT NULL CONSTRAINT DF_Merchants_IsActive DEFAULT (1)
);
GO
IF OBJECT_ID(N'logi.Orders', N'U') IS NULL
CREATE TABLE logi.Orders (
    OrderId            bigint IDENTITY(1,1) CONSTRAINT PK_Orders PRIMARY KEY,
    OrderNumber        varchar(30) NOT NULL CONSTRAINT UQ_Orders_Number UNIQUE,
    CustomerId         int NOT NULL CONSTRAINT FK_Orders_Customers REFERENCES crm.Customers(CustomerId),
    MerchantId         int NOT NULL CONSTRAINT FK_Orders_Merchants REFERENCES logi.Merchants(MerchantId),
    OrderedAt          datetime2(0) NOT NULL,
    PromisedDeliveryAt datetime2(0) NOT NULL,
    OrderValueQAR      decimal(12,2) NOT NULL CONSTRAINT CK_Orders_Value CHECK (OrderValueQAR >= 0),
    OrderStatus        varchar(20) NOT NULL CONSTRAINT DF_Orders_Status DEFAULT ('PLACED')
                       CONSTRAINT CK_Orders_Status CHECK (OrderStatus IN ('PLACED','DISPATCHED','DELIVERED','FAILED','RETURNED','CANCELLED')),
    CONSTRAINT CK_Orders_Promise CHECK (PromisedDeliveryAt >= OrderedAt)
);
GO
-- ===== crm: cases =====
IF NOT EXISTS (SELECT 1 FROM sys.sequences WHERE name = N'CaseNumberSeq' AND schema_id = SCHEMA_ID(N'crm'))
CREATE SEQUENCE crm.CaseNumberSeq AS bigint START WITH 1 INCREMENT BY 1;
GO
IF OBJECT_ID(N'crm.ServiceCases', N'U') IS NULL
CREATE TABLE crm.ServiceCases (
    CaseId             bigint IDENTITY(1,1) CONSTRAINT PK_ServiceCases PRIMARY KEY,
    CaseNumber         varchar(30) NOT NULL CONSTRAINT UQ_ServiceCases_Number UNIQUE,
    CustomerId         int NOT NULL CONSTRAINT FK_ServiceCases_Customers REFERENCES crm.Customers(CustomerId),
    OrderId            bigint NULL CONSTRAINT FK_ServiceCases_Orders REFERENCES logi.Orders(OrderId),
    CategoryId         int NOT NULL CONSTRAINT FK_ServiceCases_Categories REFERENCES crm.CaseCategories(CategoryId),
    PriorityId         tinyint NOT NULL CONSTRAINT FK_ServiceCases_Priorities REFERENCES crm.CasePriorities(PriorityId),
    StatusId           tinyint NOT NULL CONSTRAINT FK_ServiceCases_Statuses REFERENCES crm.CaseStatuses(StatusId),
    Subject            nvarchar(200) NOT NULL,
    Description        nvarchar(max) NULL,
    CreatedAt          datetime2(0) NOT NULL,          -- the SLA start instant (UTC)
    ResolvedAt         datetime2(0) NULL,
    ClosedAt           datetime2(0) NULL,
    CancelledAt        datetime2(0) NULL,
    ReopenCount        int NOT NULL CONSTRAINT DF_ServiceCases_Reopen DEFAULT (0),
    ResolutionSummary  nvarchar(1000) NULL,
    CancellationReason nvarchar(500) NULL,
    CONSTRAINT CK_ServiceCases_Subject CHECK (LEN(LTRIM(RTRIM(Subject))) > 0)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_ServiceCases_Status' AND object_id = OBJECT_ID(N'crm.ServiceCases'))
    CREATE INDEX IX_ServiceCases_Status ON crm.ServiceCases (StatusId, CreatedAt) INCLUDE (PriorityId, CategoryId);
GO
IF OBJECT_ID(N'crm.CaseStatusHistory', N'U') IS NULL
CREATE TABLE crm.CaseStatusHistory (
    HistoryId           bigint IDENTITY(1,1) CONSTRAINT PK_CaseStatusHistory PRIMARY KEY,
    CaseId              bigint NOT NULL CONSTRAINT FK_CSH_Cases REFERENCES crm.ServiceCases(CaseId),
    FromStatusId        tinyint NULL CONSTRAINT FK_CSH_From REFERENCES crm.CaseStatuses(StatusId),
    ToStatusId          tinyint NOT NULL CONSTRAINT FK_CSH_To REFERENCES crm.CaseStatuses(StatusId),
    ChangedAt           datetime2(0) NOT NULL,
    ChangedByEmployeeId int NULL CONSTRAINT FK_CSH_Emp REFERENCES ops.Employees(EmployeeId),
    Note                nvarchar(1000) NULL
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_CSH_Case' AND object_id = OBJECT_ID(N'crm.CaseStatusHistory'))
    CREATE INDEX IX_CSH_Case ON crm.CaseStatusHistory (CaseId, ChangedAt);
GO
-- ===== ops: assignments & escalations =====
IF OBJECT_ID(N'ops.CaseAssignments', N'U') IS NULL
CREATE TABLE ops.CaseAssignments (
    AssignmentId        bigint IDENTITY(1,1) CONSTRAINT PK_CaseAssignments PRIMARY KEY,
    CaseId              bigint NOT NULL CONSTRAINT FK_CA_Cases REFERENCES crm.ServiceCases(CaseId),
    EmployeeId          int NOT NULL CONSTRAINT FK_CA_Emp REFERENCES ops.Employees(EmployeeId),
    TeamId              int NULL CONSTRAINT FK_CA_Team REFERENCES ops.Teams(TeamId),
    AssignedAt          datetime2(0) NOT NULL,
    UnassignedAt        datetime2(0) NULL,
    AssignedByEmployeeId int NULL CONSTRAINT FK_CA_By REFERENCES ops.Employees(EmployeeId),
    AssignmentReason    nvarchar(300) NULL,
    CONSTRAINT CK_CA_Period CHECK (UnassignedAt IS NULL OR UnassignedAt >= AssignedAt)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_CaseAssignments_Current' AND object_id = OBJECT_ID(N'ops.CaseAssignments'))
    CREATE UNIQUE INDEX UX_CaseAssignments_Current ON ops.CaseAssignments (CaseId) WHERE UnassignedAt IS NULL;
GO
IF OBJECT_ID(N'ops.CaseEscalations', N'U') IS NULL
CREATE TABLE ops.CaseEscalations (
    EscalationId     bigint IDENTITY(1,1) CONSTRAINT PK_CaseEscalations PRIMARY KEY,
    CaseId           bigint NOT NULL CONSTRAINT FK_CE_Cases REFERENCES crm.ServiceCases(CaseId),
    FromEmployeeId   int NULL CONSTRAINT FK_CE_From REFERENCES ops.Employees(EmployeeId),
    ToEmployeeId     int NOT NULL CONSTRAINT FK_CE_To REFERENCES ops.Employees(EmployeeId),
    Reason           nvarchar(500) NOT NULL,
    EscalatedAt      datetime2(0) NOT NULL,
    EscalatedByEmployeeId int NOT NULL CONSTRAINT FK_CE_By REFERENCES ops.Employees(EmployeeId)
);
GO
