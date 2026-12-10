-- Idempotent reference/configuration data. Safe to re-run.
INSERT crm.CasePriorities (PriorityId, PriorityCode, PriorityName, SortOrder)
SELECT v.* FROM (VALUES (1,'CRITICAL',N'Critical',1),(2,'HIGH',N'High',2),(3,'MEDIUM',N'Medium',3),(4,'LOW',N'Low',4)) v(a,b,c,d)
WHERE NOT EXISTS (SELECT 1 FROM crm.CasePriorities p WHERE p.PriorityId = v.a);

INSERT crm.CaseStatuses (StatusId, StatusCode, StatusName, IsTerminal, IsResolvedState)
SELECT v.* FROM (VALUES (1,'NEW',N'New',0,0),(2,'OPEN',N'Open',0,0),(3,'IN_PROGRESS',N'In progress',0,0),(4,'PENDING_CUSTOMER',N'Pending customer',0,0),
 (5,'RESOLVED',N'Resolved',0,1),(6,'CLOSED',N'Closed',1,1),(7,'CANCELLED',N'Cancelled',1,0),(8,'REOPENED',N'Reopened',0,0)) v(a,b,c,d,e)
WHERE NOT EXISTS (SELECT 1 FROM crm.CaseStatuses s WHERE s.StatusId = v.a);

INSERT crm.CaseStatusTransitions (FromStatusId, ToStatusId)
SELECT v.* FROM (VALUES (1,2),(1,3),(1,7),(2,3),(2,4),(2,5),(2,7),(3,2),(3,4),(3,5),(3,7),(4,3),(4,5),(4,7),(5,6),(5,8),(8,3),(8,4),(8,5),(8,7)) v(a,b)
WHERE NOT EXISTS (SELECT 1 FROM crm.CaseStatusTransitions t WHERE t.FromStatusId = v.a AND t.ToStatusId = v.b);

INSERT crm.CaseCategories (CategoryCode, CategoryName)
SELECT v.* FROM (VALUES ('DELAYED_ORDER',N'Delayed order'),('FAILED_DELIVERY',N'Failed delivery'),('MERCHANT_ISSUE',N'Merchant issue'),
 ('DRIVER_ISSUE',N'Driver / assignment issue'),('COMMUNICATION',N'Communication failure'),('COMPLAINT',N'General complaint')) v(a,b)
WHERE NOT EXISTS (SELECT 1 FROM crm.CaseCategories c WHERE c.CategoryCode = v.a);

INSERT comm.CommunicationChannels (ChannelId, ChannelCode, ChannelName, IsVoice)
SELECT v.* FROM (VALUES (1,'EMAIL',N'Email',0),(2,'PHONE',N'Phone',1),(3,'SMS',N'SMS',0),(4,'WHATSAPP',N'WhatsApp',0),(5,'PORTAL',N'Portal message',0)) v(a,b,c,d)
WHERE NOT EXISTS (SELECT 1 FROM comm.CommunicationChannels c WHERE c.ChannelId = v.a);

INSERT comm.CommunicationTypes (TypeId, TypeCode, TypeName, CanQualify)
SELECT v.* FROM (VALUES (1,'RESPONSE',N'Employee response',1),(2,'CALL',N'Call',1),(3,'AUTO_ACK',N'Automated acknowledgement',0),
 (4,'CUSTOMER_MESSAGE',N'Customer message',0),(5,'INTERNAL_NOTE',N'Internal note',0)) v(a,b,c,d)
WHERE NOT EXISTS (SELECT 1 FROM comm.CommunicationTypes t WHERE t.TypeId = v.a);

INSERT ops.Teams (TeamName) SELECT v.a FROM (VALUES (N'Customer Care'),(N'Delivery Operations'),(N'Escalations')) v(a)
WHERE NOT EXISTS (SELECT 1 FROM ops.Teams t WHERE t.TeamName = v.a);

INSERT ops.Employees (EmployeeNumber, FullName, TeamId, RoleCode)
SELECT v.a, v.b, (SELECT TeamId FROM ops.Teams WHERE TeamName = v.c), v.d FROM (VALUES
 ('EMP-SYSTEM',N'System (automated actions)',NULL,'SYSTEM'),('EMP-0001',N'Agent One',N'Customer Care','AGENT'),('EMP-0002',N'Agent Two',N'Customer Care','AGENT'),
 ('EMP-0003',N'Team Lead One',N'Customer Care','TEAM_LEAD'),('EMP-0004',N'Manager One',N'Escalations','MANAGER'),
 ('EMP-D001',N'Driver One',N'Delivery Operations','DRIVER'),('EMP-D002',N'Driver Two',N'Delivery Operations','DRIVER')) v(a,b,c,d)
WHERE NOT EXISTS (SELECT 1 FROM ops.Employees e WHERE e.EmployeeNumber = v.a);

-- Qatar business calendar. Hours are LOCAL (UTC+3, no DST). Sun(0)-Thu(4) 07:00-20:00; Fri/Sat have no rows = non-working.
INSERT sla.BusinessCalendars (CalendarCode, CalendarName, UtcOffsetMinutes, EffectiveFrom)
SELECT 'QATAR_STD', N'Qatar standard operations calendar', 180, '2025-01-01'
WHERE NOT EXISTS (SELECT 1 FROM sla.BusinessCalendars WHERE CalendarCode = 'QATAR_STD');
INSERT sla.BusinessCalendarWorkingHours (CalendarId, [DayOfWeek], StartTime, EndTime)
SELECT c.CalendarId, d.n, '07:00', '20:00' FROM sla.BusinessCalendars c CROSS JOIN (VALUES (0),(1),(2),(3),(4)) d(n)
WHERE c.CalendarCode = 'QATAR_STD' AND NOT EXISTS (SELECT 1 FROM sla.BusinessCalendarWorkingHours w WHERE w.CalendarId = c.CalendarId AND w.[DayOfWeek] = d.n);
-- SAMPLE holidays only. Verify and maintain real dates (incl. moon-sighting dates for Eid) before production use.
INSERT sla.BusinessCalendarHolidays (CalendarId, HolidayDate, HolidayName)
SELECT c.CalendarId, v.d, v.n FROM sla.BusinessCalendars c CROSS JOIN (VALUES (CAST('2025-12-18' AS date), N'Qatar National Day (sample)'),(CAST('2026-12-18' AS date), N'Qatar National Day (sample)')) v(d,n)
WHERE c.CalendarCode = 'QATAR_STD' AND NOT EXISTS (SELECT 1 FROM sla.BusinessCalendarHolidays h WHERE h.CalendarId = c.CalendarId AND h.HolidayDate = v.d);

-- ILLUSTRATIVE targets (minutes of business time). Confirm real contractual targets with the business.
INSERT sla.SLAPolicies (PolicyCode, PolicyName, PriorityId, CalendarId, FirstResponseTargetMinutes, ResolutionTargetMinutes, EffectiveFrom)
SELECT v.a, v.b, v.c, (SELECT CalendarId FROM sla.BusinessCalendars WHERE CalendarCode = 'QATAR_STD'), v.d, v.e, '2025-01-01' FROM (VALUES
 ('POL-CRIT-V1',N'Critical v1',1,15,240),('POL-HIGH-V1',N'High v1',2,30,480),('POL-MED-V1',N'Medium v1',3,60,780),('POL-LOW-V1',N'Low v1',4,240,1560)) v(a,b,c,d,e)
WHERE NOT EXISTS (SELECT 1 FROM sla.SLAPolicies p WHERE p.PolicyCode = v.a);

INSERT inc.IncidentCategories (CategoryCode, CategoryName) SELECT v.a, v.b FROM (VALUES ('DELAYED_DELIVERY',N'Delayed delivery'),('FAILED_DELIVERY',N'Failed delivery'),
 ('MERCHANT_ISSUE',N'Merchant issue'),('COMM_FAILURE',N'Communication failure'),('SYSTEM',N'System issue')) v(a,b)
WHERE NOT EXISTS (SELECT 1 FROM inc.IncidentCategories c WHERE c.CategoryCode = v.a);
INSERT inc.RootCauses (RootCauseCode, RootCauseName) SELECT v.a, v.b FROM (VALUES ('RC-DRIVER-DELAY',N'Driver delay'),('RC-MERCH-PREP',N'Merchant preparation delay'),
 ('RC-ADDRESS-ERR',N'Incorrect or incomplete address'),('RC-COMM-FAIL',N'Customer communication failure'),('RC-SYSTEM',N'System outage or defect'),('RC-STOCK',N'Stock unavailable')) v(a,b)
WHERE NOT EXISTS (SELECT 1 FROM inc.RootCauses r WHERE r.RootCauseCode = v.a);
INSERT inc.ContributingFactors (FactorCode, FactorName) SELECT v.a, v.b FROM (VALUES ('CF-PEAK-VOLUME',N'Peak order volume'),('CF-WEATHER',N'Adverse weather'),
 ('CF-TRAFFIC',N'Traffic congestion'),('CF-STAFFING',N'Staff shortage'),('CF-APP-DEFECT',N'Application defect')) v(a,b)
WHERE NOT EXISTS (SELECT 1 FROM inc.ContributingFactors f WHERE f.FactorCode = v.a);
GO
