IF OBJECT_ID(N'sla.BusinessCalendars', N'U') IS NULL
CREATE TABLE sla.BusinessCalendars (
    CalendarId      int IDENTITY(1,1) CONSTRAINT PK_BusinessCalendars PRIMARY KEY,
    CalendarCode    varchar(30) NOT NULL CONSTRAINT UQ_BC_Code UNIQUE,
    CalendarName    nvarchar(100) NOT NULL,
    UtcOffsetMinutes int NOT NULL CONSTRAINT CK_BC_Offset CHECK (UtcOffsetMinutes BETWEEN -840 AND 840),
    EffectiveFrom   datetime2(0) NOT NULL,
    EffectiveTo     datetime2(0) NULL,
    IsActive        bit NOT NULL CONSTRAINT DF_BC_Active DEFAULT (1),
    CONSTRAINT CK_BC_Period CHECK (EffectiveTo IS NULL OR EffectiveTo >= EffectiveFrom)
);
GO
IF OBJECT_ID(N'sla.BusinessCalendarWorkingHours', N'U') IS NULL
CREATE TABLE sla.BusinessCalendarWorkingHours (
    CalendarId int NOT NULL CONSTRAINT FK_BCWH_Cal REFERENCES sla.BusinessCalendars(CalendarId),
    [DayOfWeek] tinyint NOT NULL CONSTRAINT CK_BCWH_Dow CHECK ([DayOfWeek] BETWEEN 0 AND 6),  -- 0=Sunday .. 6=Saturday (DATEFIRST-independent)
    StartTime  time(0) NOT NULL,   -- LOCAL time of the calendar
    EndTime    time(0) NOT NULL,
    CONSTRAINT PK_BCWH PRIMARY KEY (CalendarId, [DayOfWeek]),
    CONSTRAINT CK_BCWH_Range CHECK (EndTime > StartTime)
);
GO
IF OBJECT_ID(N'sla.BusinessCalendarHolidays', N'U') IS NULL
CREATE TABLE sla.BusinessCalendarHolidays (
    CalendarId  int NOT NULL CONSTRAINT FK_BCH_Cal REFERENCES sla.BusinessCalendars(CalendarId),
    HolidayDate date NOT NULL,     -- LOCAL calendar date
    HolidayName nvarchar(100) NOT NULL,
    CONSTRAINT PK_BCH PRIMARY KEY (CalendarId, HolidayDate)
);
GO
IF OBJECT_ID(N'sla.SLAPolicies', N'U') IS NULL
CREATE TABLE sla.SLAPolicies (
    PolicyId                   int IDENTITY(1,1) CONSTRAINT PK_SLAPolicies PRIMARY KEY,
    PolicyCode                 varchar(40) NOT NULL CONSTRAINT UQ_SLAPolicies_Code UNIQUE,
    PolicyName                 nvarchar(150) NOT NULL,
    PriorityId                 tinyint NOT NULL CONSTRAINT FK_SLAPolicies_Priority REFERENCES crm.CasePriorities(PriorityId),
    CalendarId                 int NOT NULL CONSTRAINT FK_SLAPolicies_Calendar REFERENCES sla.BusinessCalendars(CalendarId),
    FirstResponseTargetMinutes int NOT NULL CONSTRAINT CK_SLAPol_FR CHECK (FirstResponseTargetMinutes > 0),
    ResolutionTargetMinutes    int NOT NULL CONSTRAINT CK_SLAPol_Res CHECK (ResolutionTargetMinutes > 0),
    EffectiveFrom              datetime2(0) NOT NULL,
    EffectiveTo                datetime2(0) NULL,
    IsActive                   bit NOT NULL CONSTRAINT DF_SLAPol_Active DEFAULT (1),
    CONSTRAINT CK_SLAPol_Period CHECK (EffectiveTo IS NULL OR EffectiveTo >= EffectiveFrom),
    CONSTRAINT CK_SLAPol_Targets CHECK (ResolutionTargetMinutes >= FirstResponseTargetMinutes)
);
GO
IF OBJECT_ID(N'sla.CaseSLAs', N'U') IS NULL
CREATE TABLE sla.CaseSLAs (
    CaseSLAId                    bigint IDENTITY(1,1) CONSTRAINT PK_CaseSLAs PRIMARY KEY,
    CaseId                       bigint NOT NULL CONSTRAINT UQ_CaseSLAs_Case UNIQUE CONSTRAINT FK_CaseSLAs_Case REFERENCES crm.ServiceCases(CaseId),
    CalendarId                   int NOT NULL CONSTRAINT FK_CaseSLAs_Cal REFERENCES sla.BusinessCalendars(CalendarId),
    CurrentPolicyHistoryId       int NULL,   -- FK added after CaseSLAPolicyHistory exists
    SLAStartAt                   datetime2(0) NOT NULL,
    FirstResponseDueAt           datetime2(0) NOT NULL,
    OriginalFirstResponseDueAt   datetime2(0) NOT NULL,
    FirstResponseStatus          varchar(15) NOT NULL CONSTRAINT DF_CSLA_FRS DEFAULT ('PENDING')
        CONSTRAINT CK_CSLA_FRS CHECK (FirstResponseStatus IN ('PENDING','MET','MET_LATE','BREACHED','NOT_APPLICABLE')),
    FirstResponseMetAt           datetime2(0) NULL,
    FirstResponseCommunicationId bigint NULL CONSTRAINT FK_CSLA_FRComm REFERENCES comm.CaseCommunications(CommunicationId),
    FirstResponsePausedSeconds   bigint NOT NULL CONSTRAINT DF_CSLA_FRP DEFAULT (0),
    IsFirstResponsePaused        bit NOT NULL CONSTRAINT DF_CSLA_FRPF DEFAULT (0),
    ResolutionDueAt              datetime2(0) NOT NULL,
    OriginalResolutionDueAt      datetime2(0) NOT NULL,
    ResolutionStatus             varchar(15) NOT NULL CONSTRAINT DF_CSLA_RS DEFAULT ('PENDING')
        CONSTRAINT CK_CSLA_RS CHECK (ResolutionStatus IN ('PENDING','MET','MET_LATE','BREACHED','NOT_APPLICABLE')),
    ResolutionCompletedAt        datetime2(0) NULL,
    ResolutionPausedSeconds      bigint NOT NULL CONSTRAINT DF_CSLA_RP DEFAULT (0),
    IsResolutionPaused           bit NOT NULL CONSTRAINT DF_CSLA_RPF DEFAULT (0),
    LastRecalculatedAt           datetime2(3) NULL,
    CreatedAt                    datetime2(3) NOT NULL CONSTRAINT DF_CSLA_Created DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT CK_CSLA_FRMet CHECK ((CASE WHEN FirstResponseStatus IN ('MET','MET_LATE') THEN 1 ELSE 0 END) = (CASE WHEN FirstResponseMetAt IS NOT NULL THEN 1 ELSE 0 END)),
    CONSTRAINT CK_CSLA_ResDone CHECK ((CASE WHEN ResolutionStatus IN ('MET','MET_LATE') THEN 1 ELSE 0 END) = (CASE WHEN ResolutionCompletedAt IS NOT NULL THEN 1 ELSE 0 END))
);
GO
IF OBJECT_ID(N'sla.CaseSLAPolicyHistory', N'U') IS NULL
CREATE TABLE sla.CaseSLAPolicyHistory (
    HistoryId                  int IDENTITY(1,1) CONSTRAINT PK_CaseSLAPolicyHistory PRIMARY KEY,
    CaseSLAId                  bigint NOT NULL CONSTRAINT FK_CSPH_CaseSLA REFERENCES sla.CaseSLAs(CaseSLAId),
    PolicyId                   int NOT NULL CONSTRAINT FK_CSPH_Policy REFERENCES sla.SLAPolicies(PolicyId),
    CalendarId                 int NOT NULL CONSTRAINT FK_CSPH_Cal REFERENCES sla.BusinessCalendars(CalendarId),
    FirstResponseTargetMinutes int NOT NULL,   -- snapshot of the policy at assignment/change time
    ResolutionTargetMinutes    int NOT NULL,
    EffectiveFrom              datetime2(0) NOT NULL,
    EffectiveTo                datetime2(0) NULL,
    FirstResponseDueAt         datetime2(0) NULL,   -- snapshot of the deadline when this row was created
    ResolutionDueAt            datetime2(0) NULL,
    PreviousHistoryId          int NULL CONSTRAINT FK_CSPH_Prev REFERENCES sla.CaseSLAPolicyHistory(HistoryId),
    ChangeReason               nvarchar(500) NULL,
    ChangedByEmployeeId        int NULL CONSTRAINT FK_CSPH_Emp REFERENCES ops.Employees(EmployeeId),
    RecordedAt                 datetime2(3) NOT NULL CONSTRAINT DF_CSPH_Rec DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT CK_CSPH_Period CHECK (EffectiveTo IS NULL OR EffectiveTo > EffectiveFrom)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_CSPH_Current' AND object_id = OBJECT_ID(N'sla.CaseSLAPolicyHistory'))
    CREATE UNIQUE INDEX UX_CSPH_Current ON sla.CaseSLAPolicyHistory (CaseSLAId) WHERE EffectiveTo IS NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_CaseSLAs_CurrentHistory')
    ALTER TABLE sla.CaseSLAs ADD CONSTRAINT FK_CaseSLAs_CurrentHistory FOREIGN KEY (CurrentPolicyHistoryId) REFERENCES sla.CaseSLAPolicyHistory(HistoryId);
GO
IF OBJECT_ID(N'sla.CaseSLAPauses', N'U') IS NULL
CREATE TABLE sla.CaseSLAPauses (
    PauseId              bigint IDENTITY(1,1) CONSTRAINT PK_CaseSLAPauses PRIMARY KEY,
    CaseSLAId            bigint NOT NULL CONSTRAINT FK_CSP_CaseSLA REFERENCES sla.CaseSLAs(CaseSLAId),
    PauseScope           varchar(15) NOT NULL CONSTRAINT DF_CSP_Scope DEFAULT ('RESOLUTION')
        CONSTRAINT CK_CSP_Scope CHECK (PauseScope IN ('FIRST_RESPONSE','RESOLUTION','BOTH')),
    PauseStartAt         datetime2(0) NOT NULL,
    ResumedAt            datetime2(0) NULL,
    Reason               nvarchar(500) NOT NULL,
    PauseStatus          varchar(10) NOT NULL CONSTRAINT DF_CSP_Status DEFAULT ('PENDING')
        CONSTRAINT CK_CSP_Status CHECK (PauseStatus IN ('PENDING','APPROVED','REJECTED')),
    RequestedAt          datetime2(0) NOT NULL,
    RequestedByEmployeeId int NOT NULL CONSTRAINT FK_CSP_ReqBy REFERENCES ops.Employees(EmployeeId),
    DecidedAt            datetime2(0) NULL,
    DecidedByEmployeeId  int NULL CONSTRAINT FK_CSP_DecBy REFERENCES ops.Employees(EmployeeId),
    DecisionNote         nvarchar(500) NULL,
    ResumedByEmployeeId  int NULL CONSTRAINT FK_CSP_ResBy REFERENCES ops.Employees(EmployeeId),
    CONSTRAINT CK_CSP_Resume CHECK (ResumedAt IS NULL OR (PauseStatus = 'APPROVED' AND ResumedAt >= PauseStartAt)),
    CONSTRAINT CK_CSP_Decision CHECK (
        (PauseStatus = 'PENDING' AND DecidedAt IS NULL AND DecidedByEmployeeId IS NULL) OR
        (PauseStatus <> 'PENDING' AND DecidedAt IS NOT NULL AND DecidedByEmployeeId IS NOT NULL)),
    CONSTRAINT CK_CSP_Reason CHECK (LEN(LTRIM(RTRIM(Reason))) > 0)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_CSP_NoDuplicate' AND object_id = OBJECT_ID(N'sla.CaseSLAPauses'))
    CREATE UNIQUE INDEX UX_CSP_NoDuplicate ON sla.CaseSLAPauses (CaseSLAId, PauseScope, PauseStartAt) WHERE PauseStatus <> 'REJECTED';
GO
IF OBJECT_ID(N'sla.CaseSLABreaches', N'U') IS NULL
CREATE TABLE sla.CaseSLABreaches (
    BreachId        bigint IDENTITY(1,1) CONSTRAINT PK_CaseSLABreaches PRIMARY KEY,
    CaseSLAId       bigint NOT NULL CONSTRAINT FK_CSB_CaseSLA REFERENCES sla.CaseSLAs(CaseSLAId),
    BreachType      varchar(15) NOT NULL CONSTRAINT CK_CSB_Type CHECK (BreachType IN ('FIRST_RESPONSE','RESOLUTION')),
    PolicyHistoryId int NOT NULL CONSTRAINT FK_CSB_History REFERENCES sla.CaseSLAPolicyHistory(HistoryId),
    DueAt           datetime2(0) NOT NULL,
    BreachedAt      datetime2(0) NOT NULL,   -- equals DueAt: the instant the deadline was missed
    DetectedAt      datetime2(3) NOT NULL CONSTRAINT DF_CSB_Detected DEFAULT (SYSUTCDATETIME()),
    BreachStatus    varchar(30) NOT NULL CONSTRAINT DF_CSB_Status DEFAULT ('OPEN')
        CONSTRAINT CK_CSB_Status CHECK (BreachStatus IN ('OPEN','CLOSED_ON_COMPLETION','CLOSED_ON_CANCELLATION','VOIDED_BY_CORRECTION')),
    ClosedAt        datetime2(0) NULL,
    CONSTRAINT UQ_CSB_OnePerType UNIQUE (CaseSLAId, BreachType)
);
GO
