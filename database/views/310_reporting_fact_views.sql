-- ===========================================================================================================
-- Analytical fact / dimension / bridge views for Power BI Import mode (deployment order: after 300_reporting_views.sql).
-- Date keys are Qatar-local yyyymmdd (rpt.fn_LocalDateKey) and join to rpt.vw_DimDate.DateKey.
-- Views that compare with "today" use CAST(SYSUTCDATETIME() AS date), the same expression as rpt.vw_ActionStatus, so they reconcile.
-- ===========================================================================================================

-- ---- Date dimension (SQL Server, because working-day/holiday logic lives in the SLA calendar tables). 2025-01-01 .. 2028-12-31.
CREATE OR ALTER VIEW rpt.vw_DimDate AS
WITH n AS (SELECT TOP (1461) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS k FROM sys.all_objects a CROSS JOIN sys.all_objects b),
     d AS (SELECT DATEADD(DAY, k, CAST('2025-01-01' AS date)) AS [Date] FROM n),
     cal AS (SELECT CalendarId FROM sla.BusinessCalendars WHERE CalendarCode = 'QATAR_STD')
SELECT YEAR(d.[Date]) * 10000 + MONTH(d.[Date]) * 100 + DAY(d.[Date]) AS DateKey,
       d.[Date],
       YEAR(d.[Date]) AS [Year], DATEPART(QUARTER, d.[Date]) AS [Quarter], MONTH(d.[Date]) AS [Month], DATENAME(MONTH, d.[Date]) AS MonthName,
       YEAR(d.[Date]) * 100 + MONTH(d.[Date]) AS YearMonth,
       DATEDIFF(DAY, '19000107', d.[Date]) % 7 AS DayOfWeekNum,                 -- 0 = Sunday (matches sla.BusinessCalendarWorkingHours)
       DATENAME(WEEKDAY, d.[Date]) AS DayName,
       CASE WHEN EXISTS (SELECT 1 FROM sla.BusinessCalendarWorkingHours w WHERE w.CalendarId = cal.CalendarId AND w.[DayOfWeek] = DATEDIFF(DAY, '19000107', d.[Date]) % 7)
             AND NOT EXISTS (SELECT 1 FROM sla.BusinessCalendarHolidays h WHERE h.CalendarId = cal.CalendarId AND h.HolidayDate = d.[Date]) THEN 1 ELSE 0 END AS IsWorkingDay,
       CASE WHEN EXISTS (SELECT 1 FROM sla.BusinessCalendarHolidays h WHERE h.CalendarId = cal.CalendarId AND h.HolidayDate = d.[Date]) THEN 1 ELSE 0 END AS IsHoliday,
       (SELECT TOP (1) h.HolidayName FROM sla.BusinessCalendarHolidays h WHERE h.CalendarId = cal.CalendarId AND h.HolidayDate = d.[Date]) AS HolidayName
FROM d CROSS JOIN cal;
GO
-- ---- A. Delivery fact: one row per delivery.
-- Success and on-time are different flags: a delivered-late order has IsDelivered = 1 and IsOnTime = 0.
-- CreatedAt of logi.Deliveries is the row-creation time (not back-dated), so it is not exposed; assignment/out-for-delivery times come from events.
CREATE OR ALTER VIEW rpt.vw_FactDelivery AS
SELECT d.DeliveryId, o.OrderId, o.OrderNumber, m.MerchantId, m.MerchantCode, m.MerchantName, o.CustomerId,
       drv.DriverEmployeeId, drv.DriverEmployeeNumber, drv.DriverName,
       d.DeliveryStatus, o.OrderedAt, ev.FirstAssignedAt, ev.FirstOutForDeliveryAt, d.PromisedAt AS PromisedDeliveryAt, d.DeliveredAt,
       d.AttemptCount, ISNULL(ev.FailedAttemptCount, 0) AS FailedAttemptCount, o.OrderValueQAR, d.FailureReason AS LastFailureReason,
       CASE WHEN d.DeliveryStatus = 'DELIVERED' THEN 1 ELSE 0 END AS IsDelivered,
       CASE WHEN d.DeliveryStatus IN ('FAILED','RETURNED') THEN 1 ELSE 0 END AS IsFailedOrReturned,
       CASE WHEN d.DeliveryStatus IN ('DELIVERED','FAILED','RETURNED') THEN 1 ELSE 0 END AS IsEligibleCompleted,
       CASE WHEN d.DeliveryStatus = 'DELIVERED' AND d.DeliveredAt <= d.PromisedAt THEN 1 ELSE 0 END AS IsOnTime,
       CASE WHEN d.DeliveryStatus = 'DELIVERED' AND d.DeliveredAt >  d.PromisedAt THEN 1 ELSE 0 END AS IsLateDelivered,
       CASE WHEN d.DeliveryStatus = 'DELIVERED' AND d.DeliveredAt > d.PromisedAt THEN CAST(DATEDIFF(SECOND, d.PromisedAt, d.DeliveredAt) / 60.0 AS decimal(10,1)) END AS LateMinutes,
       CASE WHEN d.DeliveredAt IS NOT NULL THEN CAST(DATEDIFF(SECOND, o.OrderedAt, d.DeliveredAt) / 60.0 AS decimal(10,1)) END AS OrderToDeliveryMinutes,
       CASE WHEN d.DeliveredAt IS NOT NULL AND ev.FirstOutForDeliveryAt IS NOT NULL THEN CAST(DATEDIFF(SECOND, ev.FirstOutForDeliveryAt, d.DeliveredAt) / 60.0 AS decimal(10,1)) END AS DispatchToDeliveryMinutes,
       rpt.fn_LocalDateKey(o.OrderedAt)  AS OrderedDateKey,
       rpt.fn_LocalDateKey(d.PromisedAt) AS PromisedDateKey,
       rpt.fn_LocalDateKey(d.DeliveredAt) AS DeliveredDateKey
FROM logi.Deliveries d
JOIN logi.Orders o ON o.OrderId = d.OrderId
JOIN logi.Merchants m ON m.MerchantId = o.MerchantId
OUTER APPLY (SELECT TOP (1) a.DriverEmployeeId, e.EmployeeNumber AS DriverEmployeeNumber, e.FullName AS DriverName
             FROM logi.DeliveryAssignments a JOIN ops.Employees e ON e.EmployeeId = a.DriverEmployeeId
             WHERE a.DeliveryId = d.DeliveryId ORDER BY a.AssignedAt DESC, a.DeliveryAssignmentId DESC) drv     -- latest assigned driver
OUTER APPLY (SELECT MIN(CASE WHEN x.EventType = 'ASSIGNED' THEN x.EventAt END) AS FirstAssignedAt,
                    MIN(CASE WHEN x.EventType = 'OUT_FOR_DELIVERY' THEN x.EventAt END) AS FirstOutForDeliveryAt,
                    SUM(CASE WHEN x.EventType = 'FAILED' THEN 1 ELSE 0 END) AS FailedAttemptCount
             FROM logi.DeliveryEvents x WHERE x.DeliveryId = d.DeliveryId) ev;
GO
-- ---- B. Incident fact: one row per incident. Cases / factors / actions / investigations are pre-aggregated per incident
-- (OUTER APPLY aggregates) so no incident-level measure is multiplied. Contributing factors are exposed through rpt.vw_BridgeIncidentFactor.
CREATE OR ALTER VIEW rpt.vw_FactIncident AS
SELECT i.IncidentId, i.IncidentNumber, ic.CategoryCode AS IncidentCategoryCode, ic.CategoryName AS IncidentCategoryName, i.Severity,
       CASE i.Severity WHEN 'CRITICAL' THEN 4 WHEN 'HIGH' THEN 3 WHEN 'MEDIUM' THEN 2 ELSE 1 END AS SeverityRank,
       i.IncidentStatus, i.MerchantId, m.MerchantCode, m.MerchantName, i.DeliveryId,
       rc.RootCauseCode AS PrimaryRootCauseCode, rc.RootCauseName AS PrimaryRootCauseName,
       i.OccurredAt, i.ReportedAt, i.ClosedAt,
       CAST(DATEDIFF(SECOND, i.OccurredAt, i.ReportedAt) / 60.0 AS decimal(12,1)) AS DetectionLagMinutes,
       CASE WHEN i.ClosedAt IS NOT NULL THEN CAST(DATEDIFF(SECOND, i.OccurredAt, i.ClosedAt) / 3600.0 AS decimal(12,1)) END AS DurationHours,
       CASE WHEN i.IncidentStatus <> 'CLOSED' THEN DATEDIFF(DAY, i.OccurredAt, SYSUTCDATETIME()) END AS OpenAgeDays,
       inv.InvestigationStatus, inv.InvestigationStartedAt, inv.InvestigationCompletedAt,
       ISNULL(cs.AffectedCaseCount, 0) AS AffectedCaseCount, ISNULL(cf.ContributingFactorCount, 0) AS ContributingFactorCount,
       ISNULL(ac.ActionCount, 0) AS ActionCount, ISNULL(ac.OpenActionCount, 0) AS OpenActionCount, ISNULL(ac.OverdueActionCount, 0) AS OverdueActionCount,
       CASE WHEN i.PrimaryRootCauseId IS NOT NULL AND i.MerchantId IS NOT NULL
             AND (SELECT COUNT(*) FROM inc.Incidents j WHERE j.PrimaryRootCauseId = i.PrimaryRootCauseId AND j.MerchantId = i.MerchantId
                                                       AND ABS(DATEDIFF(DAY, j.OccurredAt, i.OccurredAt)) <= 90) >= 2 THEN 1 ELSE 0 END AS IsRecurringIncident,   -- same root cause + merchant within +/-90 days (self included)
       rpt.fn_LocalDateKey(i.OccurredAt) AS OccurredDateKey, rpt.fn_LocalDateKey(i.ClosedAt) AS ClosedDateKey
FROM inc.Incidents i
JOIN inc.IncidentCategories ic ON ic.IncidentCategoryId = i.IncidentCategoryId
LEFT JOIN logi.Merchants m ON m.MerchantId = i.MerchantId
LEFT JOIN inc.RootCauses rc ON rc.RootCauseId = i.PrimaryRootCauseId
OUTER APPLY (SELECT CASE WHEN COUNT(*) = 0 THEN 'NOT_STARTED' WHEN SUM(CASE WHEN v.CompletedAt IS NULL THEN 1 ELSE 0 END) > 0 THEN 'IN_PROGRESS' ELSE 'COMPLETED' END AS InvestigationStatus,
                    MIN(v.StartedAt) AS InvestigationStartedAt,
                    CASE WHEN SUM(CASE WHEN v.CompletedAt IS NULL THEN 1 ELSE 0 END) > 0 THEN NULL ELSE MAX(v.CompletedAt) END AS InvestigationCompletedAt
             FROM inc.Investigations v WHERE v.IncidentId = i.IncidentId) inv
OUTER APPLY (SELECT COUNT(*) AS AffectedCaseCount FROM inc.IncidentCases x WHERE x.IncidentId = i.IncidentId) cs
OUTER APPLY (SELECT COUNT(*) AS ContributingFactorCount FROM inc.IncidentContributingFactors x WHERE x.IncidentId = i.IncidentId) cf
OUTER APPLY (SELECT COUNT(*) AS ActionCount,
                    SUM(CASE WHEN a.ActionStatus IN ('OPEN','IN_PROGRESS') THEN 1 ELSE 0 END) AS OpenActionCount,
                    SUM(CASE WHEN a.ActionStatus IN ('OPEN','IN_PROGRESS') AND a.DueDate < CAST(SYSUTCDATETIME() AS date) THEN 1 ELSE 0 END) AS OverdueActionCount
             FROM inc.IncidentActions a WHERE a.IncidentId = i.IncidentId) ac;
GO
-- Bridge: many-to-many incident <-> contributing factor (use this instead of joining factors onto the incident fact).
CREATE OR ALTER VIEW rpt.vw_BridgeIncidentFactor AS
SELECT x.IncidentId, f.FactorId, f.FactorCode, f.FactorName, x.Notes
FROM inc.IncidentContributingFactors x JOIN inc.ContributingFactors f ON f.FactorId = x.FactorId;
GO
-- ---- C. Action fact: one row per incident action.
-- Schema limitations (documented, not invented): inc.IncidentActions has NO created timestamp and NO investigation link, so neither is exposed.
-- IncidentReportedAt is provided as the nearest real reference date. Overdue = still OPEN/IN_PROGRESS and DueDate before today.
CREATE OR ALTER VIEW rpt.vw_FactAction AS
SELECT a.ActionId, a.IncidentId, i.IncidentNumber, a.ActionType, a.ActionStatus, a.Description,
       a.OwnerEmployeeId, e.EmployeeNumber AS OwnerEmployeeNumber, e.FullName AS OwnerName, t.TeamName AS OwnerTeamName,
       i.ReportedAt AS IncidentReportedAt, a.DueDate, a.CompletedAt, CAST(a.CompletedAt AS date) AS CompletedDate,
       CASE WHEN a.ActionStatus IN ('OPEN','IN_PROGRESS') THEN 1 ELSE 0 END AS IsOpen,
       CASE WHEN a.ActionStatus IN ('OPEN','IN_PROGRESS') AND a.DueDate < CAST(SYSUTCDATETIME() AS date) THEN 1 ELSE 0 END AS IsOverdue,
       CASE WHEN a.ActionStatus IN ('OPEN','IN_PROGRESS') AND a.DueDate < CAST(SYSUTCDATETIME() AS date) THEN DATEDIFF(DAY, a.DueDate, CAST(SYSUTCDATETIME() AS date)) END AS DaysOverdue,
       CASE WHEN a.ActionStatus = 'COMPLETED' AND CAST(a.CompletedAt AS date) > a.DueDate THEN 1 ELSE 0 END AS IsCompletedLate,
       CASE WHEN a.ActionStatus = 'COMPLETED' AND CAST(a.CompletedAt AS date) > a.DueDate THEN DATEDIFF(DAY, a.DueDate, CAST(a.CompletedAt AS date)) END AS DaysLateWhenCompleted,
       YEAR(a.DueDate) * 10000 + MONTH(a.DueDate) * 100 + DAY(a.DueDate) AS DueDateKey,
       rpt.fn_LocalDateKey(a.CompletedAt) AS CompletedDateKey
FROM inc.IncidentActions a
JOIN inc.Incidents i ON i.IncidentId = a.IncidentId
JOIN ops.Employees e ON e.EmployeeId = a.OwnerEmployeeId
LEFT JOIN ops.Teams t ON t.TeamId = e.TeamId;
GO
-- ---- Backlog history. Rebuilt from crm.CaseStatusHistory (real, timestamped transitions); nothing is estimated from current state.
-- Backlog on a Qatar-local day = cases whose status at END of that day is NEW/OPEN/IN_PROGRESS/PENDING_CUSTOMER/REOPENED.
-- Limits: only STATUS is point-in-time reconstructable (priority is fixed per case; assignment/SLA state as-of a past date would need
-- a nightly snapshot table). Days with an empty backlog return no rows.
CREATE OR ALTER VIEW rpt.vw_CaseStatusInterval AS
SELECT h.CaseId, h.ToStatusId AS StatusId, s.StatusCode,
       CASE WHEN s.IsTerminal = 0 AND s.IsResolvedState = 0 THEN 1 ELSE 0 END AS IsBacklogStatus,
       h.ChangedAt AS ValidFrom,
       LEAD(h.ChangedAt) OVER (PARTITION BY h.CaseId ORDER BY h.ChangedAt, h.HistoryId) AS ValidTo
FROM crm.CaseStatusHistory h JOIN crm.CaseStatuses s ON s.StatusId = h.ToStatusId;
GO
CREATE OR ALTER VIEW rpt.vw_BacklogDaily AS
SELECT dd.DateKey, dd.[Date], pr.PriorityCode, COUNT(*) AS OpenBacklogCases
FROM rpt.vw_DimDate dd
CROSS JOIN (SELECT UtcOffsetMinutes AS UtcOffsetMins FROM sla.BusinessCalendars WHERE CalendarCode = 'QATAR_STD') tz
JOIN rpt.vw_CaseStatusInterval iv
  ON iv.IsBacklogStatus = 1
 AND iv.ValidFrom <  DATEADD(MINUTE, -tz.UtcOffsetMins, CAST(DATEADD(DAY, 1, dd.[Date]) AS datetime2(0)))
 AND (iv.ValidTo IS NULL OR iv.ValidTo >= DATEADD(MINUTE, -tz.UtcOffsetMins, CAST(DATEADD(DAY, 1, dd.[Date]) AS datetime2(0))))
JOIN crm.ServiceCases c ON c.CaseId = iv.CaseId
JOIN crm.CasePriorities pr ON pr.PriorityId = c.PriorityId
WHERE dd.[Date] <= CAST(DATEADD(MINUTE, (SELECT UtcOffsetMinutes FROM sla.BusinessCalendars WHERE CalendarCode = 'QATAR_STD'), SYSUTCDATETIME()) AS date)
GROUP BY dd.DateKey, dd.[Date], pr.PriorityCode;
GO
