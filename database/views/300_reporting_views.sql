-- Reporting views read stored, authoritative SLA outcomes; they do not re-implement SLA logic.
-- Compliance % = MET / (MET + MET_LATE + BREACHED). PENDING and NOT_APPLICABLE are excluded from the denominator.
CREATE OR ALTER VIEW rpt.vw_CaseSLADetail AS
SELECT c.CaseId, c.CaseNumber, c.CreatedAt, c.ResolvedAt, c.ClosedAt, st.StatusCode AS CaseStatus, pr.PriorityCode, cat.CategoryCode,
       cs.CaseSLAId, pol.PolicyCode AS CurrentPolicyCode, cs.SLAStartAt,
       cs.FirstResponseDueAt, cs.OriginalFirstResponseDueAt, cs.FirstResponseStatus, cs.FirstResponseMetAt,
       cs.ResolutionDueAt, cs.OriginalResolutionDueAt, cs.ResolutionStatus, cs.ResolutionCompletedAt,
       cs.FirstResponsePausedSeconds, cs.ResolutionPausedSeconds,
       CASE WHEN cs.FirstResponseMetAt IS NULL THEN NULL
            ELSE sla.fn_BusinessSecondsBetween(cs.CalendarId, cs.SLAStartAt, cs.FirstResponseMetAt) - cs.FirstResponsePausedSeconds END AS FirstResponseBusinessSeconds,
       CASE WHEN cs.ResolutionCompletedAt IS NULL THEN NULL
            ELSE sla.fn_BusinessSecondsBetween(cs.CalendarId, cs.SLAStartAt, cs.ResolutionCompletedAt) - cs.ResolutionPausedSeconds END AS ResolutionBusinessSeconds,
       -- ---- columns appended for Power BI (additive; existing columns and order unchanged)
       rpt.fn_LocalDateKey(c.CreatedAt)  AS CreatedDateKey,
       rpt.fn_LocalDateKey(c.ResolvedAt) AS ResolvedDateKey,
       rpt.fn_LocalDateKey(c.ClosedAt)   AS ClosedDateKey,
       asg.EmployeeId     AS CurrentAssigneeEmployeeId,
       asg.EmployeeNumber AS CurrentAssigneeNumber,
       asg.FullName       AS CurrentAssigneeName,
       asg.TeamName       AS CurrentTeamName,
       CASE WHEN st.IsTerminal = 0 AND st.IsResolvedState = 0 THEN 1 ELSE 0 END AS IsOpenCase,
       CASE WHEN st.IsTerminal = 0 AND st.IsResolvedState = 0 AND asg.EmployeeId IS NULL THEN 1 ELSE 0 END AS IsUnassigned,
       CASE WHEN EXISTS (SELECT 1 FROM sla.CaseSLABreaches b WHERE b.CaseSLAId = cs.CaseSLAId AND b.BreachType = 'RESOLUTION' AND b.BreachStatus = 'OPEN') THEN 1 ELSE 0 END AS OpenResolutionBreach,
       CASE WHEN EXISTS (SELECT 1 FROM sla.CaseSLABreaches b WHERE b.CaseSLAId = cs.CaseSLAId AND b.BreachType = 'FIRST_RESPONSE' AND b.BreachStatus = 'OPEN') THEN 1 ELSE 0 END AS OpenFirstResponseBreach
FROM crm.ServiceCases c
JOIN crm.CaseStatuses st ON st.StatusId = c.StatusId
JOIN crm.CasePriorities pr ON pr.PriorityId = c.PriorityId
JOIN crm.CaseCategories cat ON cat.CategoryId = c.CategoryId
LEFT JOIN sla.CaseSLAs cs ON cs.CaseId = c.CaseId
LEFT JOIN sla.CaseSLAPolicyHistory h ON h.HistoryId = cs.CurrentPolicyHistoryId
LEFT JOIN sla.SLAPolicies pol ON pol.PolicyId = h.PolicyId
OUTER APPLY (SELECT TOP (1) e.EmployeeId, e.EmployeeNumber, e.FullName, t.TeamName
             FROM ops.CaseAssignments a JOIN ops.Employees e ON e.EmployeeId = a.EmployeeId LEFT JOIN ops.Teams t ON t.TeamId = e.TeamId
             WHERE a.CaseId = c.CaseId AND a.UnassignedAt IS NULL) asg;   -- at most one current assignment (filtered unique index): no fan-out
GO
CREATE OR ALTER VIEW rpt.vw_SLAComplianceByPriority AS
-- Original columns (unchanged): FirstResponseMet, FirstResponseMissed (= MET_LATE + BREACHED), ResolutionMet, ResolutionMissed, *CompliancePct.
-- Appended KPI columns keep LATE and BREACHED distinct:
--   *Late      = outcome MET_LATE   (completed, but after the deadline)
--   *Breached  = outcome BREACHED   (deadline passed, not completed; also cases cancelled after a breach)
--   OpenResolutionBreaches        = RESOLUTION breach rows whose status is still OPEN (live breaches)
--   HistoricalResolutionBreaches  = ResolutionBreached - OpenResolutionBreaches (breached cases cancelled afterwards)
--   *Measured  = MET + MET_LATE + BREACHED (compliance denominator; PENDING and NOT_APPLICABLE excluded)
--   *MissRatePct = (Late + Breached) / Measured * 100  (this is 100 - CompliancePct; it is a MISS rate, not a breach rate)
SELECT d.PriorityCode,
       SUM(CASE WHEN d.FirstResponseStatus = 'MET' THEN 1 ELSE 0 END) AS FirstResponseMet,
       SUM(CASE WHEN d.FirstResponseStatus IN ('MET_LATE','BREACHED') THEN 1 ELSE 0 END) AS FirstResponseMissed,
       SUM(CASE WHEN d.ResolutionStatus = 'MET' THEN 1 ELSE 0 END) AS ResolutionMet,
       SUM(CASE WHEN d.ResolutionStatus IN ('MET_LATE','BREACHED') THEN 1 ELSE 0 END) AS ResolutionMissed,
       CAST(100.0 * SUM(CASE WHEN d.FirstResponseStatus = 'MET' THEN 1 ELSE 0 END)
            / NULLIF(SUM(CASE WHEN d.FirstResponseStatus IN ('MET','MET_LATE','BREACHED') THEN 1 ELSE 0 END), 0) AS decimal(5,2)) AS FirstResponseCompliancePct,
       CAST(100.0 * SUM(CASE WHEN d.ResolutionStatus = 'MET' THEN 1 ELSE 0 END)
            / NULLIF(SUM(CASE WHEN d.ResolutionStatus IN ('MET','MET_LATE','BREACHED') THEN 1 ELSE 0 END), 0) AS decimal(5,2)) AS ResolutionCompliancePct,
       -- ---- appended
       SUM(CASE WHEN d.FirstResponseStatus = 'MET_LATE' THEN 1 ELSE 0 END) AS FirstResponseLate,
       SUM(CASE WHEN d.FirstResponseStatus = 'BREACHED' THEN 1 ELSE 0 END) AS FirstResponseBreached,
       SUM(CASE WHEN d.ResolutionStatus = 'MET_LATE' THEN 1 ELSE 0 END) AS ResolutionLate,
       SUM(CASE WHEN d.ResolutionStatus = 'BREACHED' THEN 1 ELSE 0 END) AS ResolutionBreached,
       SUM(d.OpenResolutionBreach) AS OpenResolutionBreaches,
       SUM(CASE WHEN d.ResolutionStatus = 'BREACHED' THEN 1 ELSE 0 END) - SUM(d.OpenResolutionBreach) AS HistoricalResolutionBreaches,
       SUM(d.OpenFirstResponseBreach) AS OpenFirstResponseBreaches,
       SUM(CASE WHEN d.FirstResponseStatus IN ('MET','MET_LATE','BREACHED') THEN 1 ELSE 0 END) AS FirstResponseMeasured,
       SUM(CASE WHEN d.ResolutionStatus IN ('MET','MET_LATE','BREACHED') THEN 1 ELSE 0 END) AS ResolutionMeasured,
       CAST(100.0 * SUM(CASE WHEN d.FirstResponseStatus IN ('MET_LATE','BREACHED') THEN 1 ELSE 0 END)
            / NULLIF(SUM(CASE WHEN d.FirstResponseStatus IN ('MET','MET_LATE','BREACHED') THEN 1 ELSE 0 END), 0) AS decimal(5,2)) AS FirstResponseMissRatePct,
       CAST(100.0 * SUM(CASE WHEN d.ResolutionStatus IN ('MET_LATE','BREACHED') THEN 1 ELSE 0 END)
            / NULLIF(SUM(CASE WHEN d.ResolutionStatus IN ('MET','MET_LATE','BREACHED') THEN 1 ELSE 0 END), 0) AS decimal(5,2)) AS ResolutionMissRatePct
FROM rpt.vw_CaseSLADetail d WHERE d.CaseSLAId IS NOT NULL GROUP BY d.PriorityCode;
GO
-- Workload is a COUNT of currently open assigned cases. It is deliberately not a productivity score.
CREATE OR ALTER VIEW rpt.vw_OpenWorkloadByEmployee AS
SELECT e.EmployeeId, e.EmployeeNumber, e.FullName, t.TeamName, COUNT(c.CaseId) AS OpenAssignedCases
FROM ops.Employees e
LEFT JOIN ops.Teams t ON t.TeamId = e.TeamId
LEFT JOIN ops.CaseAssignments a ON a.EmployeeId = e.EmployeeId AND a.UnassignedAt IS NULL
LEFT JOIN crm.ServiceCases c ON c.CaseId = a.CaseId AND c.StatusId IN (SELECT StatusId FROM crm.CaseStatuses WHERE IsTerminal = 0 AND IsResolvedState = 0)
WHERE e.RoleCode IN ('AGENT','TEAM_LEAD','MANAGER')
GROUP BY e.EmployeeId, e.EmployeeNumber, e.FullName, t.TeamName;
GO
CREATE OR ALTER VIEW rpt.vw_DeliveryPerformanceByMerchant AS
-- Original columns unchanged. SuccessRatePct = Delivered / EligibleCompleted  (outcome only).
-- Appended: OnTimeDeliveryRatePct = OnTimeDeliveries / EligibleCompletedDeliveries * 100  (outcome AND timeliness)
--   EligibleCompletedDeliveries = deliveries whose status is DELIVERED, FAILED or RETURNED (same population as SuccessRatePct)
--   OnTimeDeliveries            = DELIVERED with DeliveredAt <= PromisedAt (exactly at the promise counts as on time)
--   A delivered-late order counts in the denominator but NOT the numerator; in-flight (PENDING/ASSIGNED/OUT_FOR_DELIVERY) are excluded.
SELECT m.MerchantCode, m.MerchantName, COUNT(d.DeliveryId) AS Deliveries,
       SUM(CASE WHEN d.DeliveryStatus = 'DELIVERED' THEN 1 ELSE 0 END) AS Delivered,
       SUM(CASE WHEN d.DeliveryStatus IN ('FAILED','RETURNED') THEN 1 ELSE 0 END) AS FailedOrReturned,
       SUM(CASE WHEN d.DeliveredAt > d.PromisedAt THEN 1 ELSE 0 END) AS DeliveredLate,
       CAST(100.0 * SUM(CASE WHEN d.DeliveryStatus = 'DELIVERED' THEN 1 ELSE 0 END)
            / NULLIF(SUM(CASE WHEN d.DeliveryStatus IN ('DELIVERED','FAILED','RETURNED') THEN 1 ELSE 0 END), 0) AS decimal(5,2)) AS SuccessRatePct,
       -- ---- appended
       SUM(CASE WHEN d.DeliveryStatus IN ('DELIVERED','FAILED','RETURNED') THEN 1 ELSE 0 END) AS EligibleCompletedDeliveries,
       SUM(CASE WHEN d.DeliveryStatus = 'DELIVERED' AND d.DeliveredAt <= d.PromisedAt THEN 1 ELSE 0 END) AS OnTimeDeliveries,
       CAST(100.0 * SUM(CASE WHEN d.DeliveryStatus = 'DELIVERED' AND d.DeliveredAt <= d.PromisedAt THEN 1 ELSE 0 END)
            / NULLIF(SUM(CASE WHEN d.DeliveryStatus IN ('DELIVERED','FAILED','RETURNED') THEN 1 ELSE 0 END), 0) AS decimal(5,2)) AS OnTimeDeliveryRatePct,
       SUM(CASE WHEN d.DeliveryStatus IN ('PENDING','ASSIGNED','OUT_FOR_DELIVERY') THEN 1 ELSE 0 END) AS InFlightDeliveries,
       ISNULL(SUM(d.AttemptCount), 0) AS TotalAttempts
FROM logi.Merchants m
LEFT JOIN logi.Orders o ON o.MerchantId = m.MerchantId
LEFT JOIN logi.Deliveries d ON d.OrderId = o.OrderId
GROUP BY m.MerchantCode, m.MerchantName;
GO
CREATE OR ALTER VIEW rpt.vw_RootCauseSummary AS
SELECT rc.RootCauseCode, rc.RootCauseName, COUNT(DISTINCT i.IncidentId) AS Incidents, COUNT(DISTINCT ic.CaseId) AS AffectedCases
FROM inc.RootCauses rc
LEFT JOIN inc.Incidents i ON i.PrimaryRootCauseId = rc.RootCauseId
LEFT JOIN inc.IncidentCases ic ON ic.IncidentId = i.IncidentId
GROUP BY rc.RootCauseCode, rc.RootCauseName;
GO
-- Recurring = same primary root cause AND same merchant, 2+ incidents in the trailing 90 days (threshold is illustrative).
CREATE OR ALTER VIEW rpt.vw_RecurringIncidents AS
SELECT rc.RootCauseCode, i.MerchantId, COUNT(*) AS IncidentCount, MIN(i.OccurredAt) AS FirstOccurredAt, MAX(i.OccurredAt) AS LastOccurredAt
FROM inc.Incidents i JOIN inc.RootCauses rc ON rc.RootCauseId = i.PrimaryRootCauseId
WHERE i.OccurredAt >= DATEADD(DAY, -90, SYSUTCDATETIME())
GROUP BY rc.RootCauseCode, i.MerchantId HAVING COUNT(*) >= 2;
GO
CREATE OR ALTER VIEW rpt.vw_ActionStatus AS
SELECT a.ActionType, a.ActionStatus, COUNT(*) AS Actions,
       SUM(CASE WHEN a.ActionStatus IN ('OPEN','IN_PROGRESS') AND a.DueDate < CAST(SYSUTCDATETIME() AS date) THEN 1 ELSE 0 END) AS Overdue
FROM inc.IncidentActions a GROUP BY a.ActionType, a.ActionStatus;
GO
