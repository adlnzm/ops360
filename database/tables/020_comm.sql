IF OBJECT_ID(N'comm.CommunicationChannels', N'U') IS NULL
CREATE TABLE comm.CommunicationChannels (
    ChannelId   tinyint NOT NULL CONSTRAINT PK_CommChannels PRIMARY KEY,
    ChannelCode varchar(20) NOT NULL CONSTRAINT UQ_CommChannels_Code UNIQUE,
    ChannelName nvarchar(50) NOT NULL,
    IsVoice     bit NOT NULL
);
GO
IF OBJECT_ID(N'comm.CommunicationTypes', N'U') IS NULL
CREATE TABLE comm.CommunicationTypes (
    TypeId     tinyint NOT NULL CONSTRAINT PK_CommTypes PRIMARY KEY,
    TypeCode   varchar(20) NOT NULL CONSTRAINT UQ_CommTypes_Code UNIQUE,
    TypeName   nvarchar(60) NOT NULL,
    CanQualify bit NOT NULL      -- type-level gate for first-response qualification
);
GO
IF OBJECT_ID(N'comm.CaseCommunications', N'U') IS NULL
CREATE TABLE comm.CaseCommunications (
    CommunicationId   bigint IDENTITY(1,1) CONSTRAINT PK_CaseCommunications PRIMARY KEY,
    CaseId            bigint NOT NULL CONSTRAINT FK_CC_Cases REFERENCES crm.ServiceCases(CaseId),
    ChannelId         tinyint NOT NULL CONSTRAINT FK_CC_Channel REFERENCES comm.CommunicationChannels(ChannelId),
    TypeId            tinyint NOT NULL CONSTRAINT FK_CC_Type REFERENCES comm.CommunicationTypes(TypeId),
    Direction         varchar(3) NOT NULL CONSTRAINT CK_CC_Direction CHECK (Direction IN ('IN','OUT')),
    EmployeeId        int NULL CONSTRAINT FK_CC_Emp REFERENCES ops.Employees(EmployeeId),
    IsAutomated       bit NOT NULL CONSTRAINT DF_CC_Auto DEFAULT (0),
    CallOutcome       varchar(20) NULL CONSTRAINT CK_CC_Outcome CHECK (CallOutcome IN ('ANSWERED','UNANSWERED','VOICEMAIL')),
    Subject           nvarchar(200) NULL,
    Body              nvarchar(max) NULL,
    OccurredAt        datetime2(0) NOT NULL,
    ExternalReference varchar(100) NULL,
    RecordedAt        datetime2(3) NOT NULL CONSTRAINT DF_CC_Recorded DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT CK_CC_HumanOutboundNeedsEmployee CHECK (Direction = 'IN' OR IsAutomated = 1 OR EmployeeId IS NOT NULL)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_CC_ExternalRef' AND object_id = OBJECT_ID(N'comm.CaseCommunications'))
    CREATE UNIQUE INDEX UX_CC_ExternalRef ON comm.CaseCommunications (CaseId, ChannelId, ExternalReference) WHERE ExternalReference IS NOT NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_CC_Case' AND object_id = OBJECT_ID(N'comm.CaseCommunications'))
    CREATE INDEX IX_CC_Case ON comm.CaseCommunications (CaseId, OccurredAt);
GO
IF OBJECT_ID(N'comm.CommunicationQualifications', N'U') IS NULL
CREATE TABLE comm.CommunicationQualifications (
    CommunicationId bigint NOT NULL CONSTRAINT PK_CommQual PRIMARY KEY CONSTRAINT FK_CQ_Comm REFERENCES comm.CaseCommunications(CommunicationId),
    IsQualifying    bit NOT NULL,
    ReasonCode      varchar(40) NOT NULL,
    EvaluatedAt     datetime2(3) NOT NULL CONSTRAINT DF_CQ_Eval DEFAULT (SYSUTCDATETIME())
);
GO
