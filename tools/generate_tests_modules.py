"""Generates tests for phases 2-6 (case lifecycle, assignments, incidents, deliveries), integration and reporting."""
from generate_tests import *

CREATE = lambda cat='DELAYED_ORDER', cust='@Cust', subj="N'Order delayed'", at=S0, order='NULL': (
    f"EXEC crm.usp_CreateServiceCase @CustomerId={cust}, @CategoryCode='{cat}', @PriorityCode='MEDIUM', @Subject={subj}, @OrderId={order}, @CreatedByEmployeeId=@Agent, @CreatedAtUtc='{at}', @CaseId=@CaseId OUTPUT, @CaseSLAId=@SlaId OUTPUT;")
# ---------- Phase 2: case lifecycle ----------
cl = [
 scen('CL-01','Unknown category rejected','ERR 50502', CREATE(cat='NOPE')),
 scen('CL-02','Blank subject rejected','ERR 50504', CREATE(subj="N'   '")),
 scen('CL-03','Unknown customer rejected','ERR 50501', CREATE(cust='-1')),
 scen('CL-04','Order belonging to another customer rejected','ERR 50506',
      "SET @Mer=(SELECT MerchantId FROM logi.Merchants WHERE MerchantCode='MER-0001');\nINSERT logi.Orders (OrderNumber,CustomerId,MerchantId,OrderedAt,PromisedDeliveryAt,OrderValueQAR) SELECT 'ORD-CL4',CustomerId,@Mer,'2026-03-01T06:00:00','2026-03-01T12:00:00',50 FROM crm.Customers WHERE CustomerNumber='CUST-0002';\nSET @Ord=SCOPE_IDENTITY();\n"+CREATE(order='@Ord')),
 scen('CL-05','New case starts in NEW with a formatted case number','status=NEW;numFormat=1', CREATE(),
      "SELECT @Act = CONCAT('status=',st.StatusCode,';numFormat=',CASE WHEN c.CaseNumber LIKE 'SO-[0-9][0-9][0-9][0-9][0-9][0-9]' THEN 1 ELSE 0 END) FROM crm.ServiceCases c JOIN crm.CaseStatuses st ON st.StatusId=c.StatusId WHERE c.CaseId=@CaseId;"),
 scen('CL-06','Creation writes status history and an audit event','history=1;events=1', CREATE(),
      "SET @Act = CONCAT('history=',(SELECT COUNT(*) FROM crm.CaseStatusHistory WHERE CaseId=@CaseId),';events=',(SELECT COUNT(*) FROM audit.CaseEvents WHERE CaseId=@CaseId AND EventType='CASE_CREATED'));"),
 scen('CL-07','Transition before case creation rejected','ERR 50515', CREATE()+"\n"+trans('OPEN','2026-03-01T07:00:00')),
 scen('CL-08','Unknown target status rejected','ERR 50511', CREATE()+"\n"+trans('FLYING','2026-03-01T09:00:00')),
]
write('database/case_lifecycle/case_lifecycle.sql', 'CL', 'Case lifecycle', cl)

# ---------- Phase 5: assignments ----------
ASG = lambda emp, at, by='@Lead', reason='Routing': f"EXEC ops.usp_AssignCase @CaseId=@CaseId, @EmployeeId={emp}, @AssignedByEmployeeId={by}, @Reason=N'{reason}', @AtUtc='{at}', @AssignmentId=@Aid OUTPUT;"
CUR = "(SELECT COUNT(*) FROM ops.CaseAssignments WHERE CaseId=@CaseId AND UnassignedAt IS NULL)"
TOT = "(SELECT COUNT(*) FROM ops.CaseAssignments WHERE CaseId=@CaseId)"
asg = [
 scen('AS-01','First assignment creates one current assignment','current=1;total=1', new(S0)+"\n"+ASG('@Agent','2026-03-01T08:05:00'), f"SET @Act = CONCAT('current=',{CUR},';total=',{TOT});"),
 scen('AS-02','Reassignment closes the previous assignment and keeps history','current=1;total=2;firstClosed=1',
      new(S0)+"\n"+ASG('@Agent','2026-03-01T08:05:00')+"\n"+ASG('@Agent2','2026-03-01T09:00:00',reason='Rebalance'),
      f"SET @Act = CONCAT('current=',{CUR},';total=',{TOT},';firstClosed=',(SELECT COUNT(*) FROM ops.CaseAssignments WHERE CaseId=@CaseId AND EmployeeId=@Agent AND UnassignedAt IS NOT NULL));"),
 scen('AS-03','Assigning to the current assignee rejected','ERR 50604', new(S0)+"\n"+ASG('@Agent','2026-03-01T08:05:00')+"\n"+ASG('@Agent','2026-03-01T09:00:00')),
 scen('AS-04','Assigning a resolved case rejected','ERR 50602', new(S0, fr='2026-03-01T08:20:00')+"\n"+resolve('2026-03-01T08:30:00','2026-03-01T11:00:00')+"\n"+ASG('@Agent','2026-03-01T12:00:00')),
 scen('AS-05','Escalation target must be team lead/manager','ERR 50611', new(S0)+"\nEXEC ops.usp_EscalateCase @CaseId=@CaseId, @ToEmployeeId=@Agent2, @Reason=N'Customer threatening to cancel', @EscalatedByEmployeeId=@Agent, @AtUtc='2026-03-01T09:00:00';"),
 scen('AS-06','Escalation reassigns to the lead and records the escalation','escalations=1;currentIsLead=1',
      new(S0)+"\n"+ASG('@Agent','2026-03-01T08:05:00')+"\nEXEC ops.usp_EscalateCase @CaseId=@CaseId, @ToEmployeeId=@Lead, @Reason=N'Customer threatening to cancel', @EscalatedByEmployeeId=@Agent, @AtUtc='2026-03-01T09:00:00';",
      "SET @Act = CONCAT('escalations=',(SELECT COUNT(*) FROM ops.CaseEscalations WHERE CaseId=@CaseId),';currentIsLead=',(SELECT COUNT(*) FROM ops.CaseAssignments WHERE CaseId=@CaseId AND UnassignedAt IS NULL AND EmployeeId=@Lead));"),
 scen('AS-07','A driver cannot be assigned a customer case','ERR 50603', new(S0)+"\n"+ASG('@Drv','2026-03-01T08:05:00')),
 scen('AS-08','Assignment before the previous one rejected','ERR 50605', new(S0)+"\n"+ASG('@Agent','2026-03-01T09:00:00')+"\n"+ASG('@Agent2','2026-03-01T08:30:00')),
 scen('AS-09','Workload view reconciles to base tables','diff=0', new(S0)+"\n"+ASG('@Agent','2026-03-01T08:05:00'),
      "SET @Act = CONCAT('diff=',(SELECT OpenAssignedCases FROM rpt.vw_OpenWorkloadByEmployee WHERE EmployeeId=@Agent) - (SELECT COUNT(*) FROM ops.CaseAssignments a JOIN crm.ServiceCases c ON c.CaseId=a.CaseId JOIN crm.CaseStatuses s ON s.StatusId=c.StatusId WHERE a.EmployeeId=@Agent AND a.UnassignedAt IS NULL AND s.IsTerminal=0 AND s.IsResolvedState=0));"),
]
write('database/assignments/assignments.sql', 'AS', 'Assignment and workforce management', asg)

# ---------- Phase 4: incidents ----------
INCNEW = ("SET @Mer=(SELECT MerchantId FROM logi.Merchants WHERE MerchantCode='MER-0001');\n"
          "EXEC inc.usp_CreateIncident @CategoryCode='DELAYED_DELIVERY', @Title=N'Late deliveries from merchant', @Severity='HIGH', @MerchantId=@Mer, @OccurredAtUtc='2026-03-01T06:00:00', @ReportedAtUtc='2026-03-01T07:00:00', @IncidentId=@Inc OUTPUT;")
INV = ("EXEC inc.usp_StartInvestigation @IncidentId=@Inc, @LeadEmployeeId=@Lead, @StartedAtUtc='2026-03-01T07:30:00', @InvestigationId=@Inv OUTPUT;\n"
       "EXEC inc.usp_CompleteInvestigation @InvestigationId=@Inv, @Findings=N'Driver shortage during peak hours', @Evidence=N'Dispatch log', @CompletedAtUtc='2026-03-01T09:00:00';")
RC = "EXEC inc.usp_SetPrimaryRootCause @IncidentId=@Inc, @RootCauseCode='RC-DRIVER-DELAY';"
ACT = lambda t='CORRECTIVE': f"EXEC inc.usp_CreateIncidentAction @IncidentId=@Inc, @ActionType='{t}', @Description=N'Add standby drivers at peak', @OwnerEmployeeId=@Lead, @DueDate='2026-03-15', @ActionId=@Aid OUTPUT;"
ACTDONE = "EXEC inc.usp_CompleteIncidentAction @ActionId=@Aid, @CompletedAtUtc='2026-03-10T10:00:00', @CompletionNote=N'Rota changed';"
inc = [
 scen('IN-01','One incident affecting two cases','links=2', INCNEW+"\n"+new(S0)+"\n"+new(S0,cid='@Case2',sid='@Sla2')+"\nEXEC inc.usp_LinkIncidentCase @IncidentId=@Inc, @CaseId=@CaseId, @AtUtc='2026-03-01T09:00:00';\nEXEC inc.usp_LinkIncidentCase @IncidentId=@Inc, @CaseId=@Case2, @AtUtc='2026-03-01T09:00:00';",
      "SET @Act = CONCAT('links=',(SELECT COUNT(*) FROM inc.IncidentCases WHERE IncidentId=@Inc));"),
 scen('IN-02','Root cause refused without a completed investigation','ERR 50743', INCNEW+"\n"+RC),
 scen('IN-03','Closure refused without a primary root cause','ERR 50783', INCNEW+"\n"+INV+"\nEXEC inc.usp_CloseIncident @IncidentId=@Inc, @ClosedAtUtc='2026-03-11T10:00:00';"),
 scen('IN-04','Full lifecycle: investigate, root cause, factor, corrective action, close','status=CLOSED;rc=RC-DRIVER-DELAY;factors=1;actions=1',
      INCNEW+"\n"+INV+"\n"+RC+"\nEXEC inc.usp_AddContributingFactor @IncidentId=@Inc, @FactorCode='CF-TRAFFIC';\n"+ACT()+"\n"+ACTDONE+"\nEXEC inc.usp_CloseIncident @IncidentId=@Inc, @ClosedAtUtc='2026-03-11T10:00:00';",
      "SELECT @Act = CONCAT('status=',i.IncidentStatus,';rc=',rc.RootCauseCode,';factors=',(SELECT COUNT(*) FROM inc.IncidentContributingFactors WHERE IncidentId=@Inc),';actions=',(SELECT COUNT(*) FROM inc.IncidentActions WHERE IncidentId=@Inc)) FROM inc.Incidents i JOIN inc.RootCauses rc ON rc.RootCauseId=i.PrimaryRootCauseId WHERE i.IncidentId=@Inc;"),
 scen('IN-05','Open action blocks closure','ERR 50785', INCNEW+"\n"+INV+"\n"+RC+"\n"+ACT()+"\nEXEC inc.usp_CloseIncident @IncidentId=@Inc, @ClosedAtUtc='2026-03-11T10:00:00';"),
 scen('IN-06','Duplicate contributing factor rejected','ERR 50752', INCNEW+"\nEXEC inc.usp_AddContributingFactor @IncidentId=@Inc, @FactorCode='CF-TRAFFIC';\nEXEC inc.usp_AddContributingFactor @IncidentId=@Inc, @FactorCode='CF-TRAFFIC';"),
 scen('IN-07','Linking the same case twice rejected','ERR 50713', INCNEW+"\n"+new(S0)+"\nEXEC inc.usp_LinkIncidentCase @IncidentId=@Inc, @CaseId=@CaseId, @AtUtc='2026-03-01T09:00:00';\nEXEC inc.usp_LinkIncidentCase @IncidentId=@Inc, @CaseId=@CaseId, @AtUtc='2026-03-01T09:05:00';"),
 scen('IN-08','Reported time before occurrence rejected','ERR 50703', "EXEC inc.usp_CreateIncident @CategoryCode='SYSTEM', @Title=N'Outage', @Severity='LOW', @OccurredAtUtc='2026-03-01T08:00:00', @ReportedAtUtc='2026-03-01T07:00:00', @IncidentId=@Inc OUTPUT;"),
 scen('IN-09','Closure needs a corrective (not only preventive) action','ERR 50784', INCNEW+"\n"+INV+"\n"+RC+"\n"+ACT('PREVENTIVE')+"\n"+ACTDONE+"\nEXEC inc.usp_CloseIncident @IncidentId=@Inc, @ClosedAtUtc='2026-03-11T10:00:00';"),
 scen('IN-10','Recurring incidents (same root cause + merchant) surface in the recurrence view','recurring=1',
      "SET @Dt = DATEADD(DAY,-1,sla.fn_NowUtc());\nSET @Mer=(SELECT MerchantId FROM logi.Merchants WHERE MerchantCode='MER-0001');\n"
      "EXEC inc.usp_CreateIncident @CategoryCode='DELAYED_DELIVERY', @Title=N'Late 1', @Severity='HIGH', @MerchantId=@Mer, @OccurredAtUtc=@Dt, @ReportedAtUtc=@Dt, @IncidentId=@Inc OUTPUT;\n"
      "EXEC inc.usp_StartInvestigation @IncidentId=@Inc, @LeadEmployeeId=@Lead, @StartedAtUtc=@Dt, @InvestigationId=@Inv OUTPUT;\nEXEC inc.usp_CompleteInvestigation @InvestigationId=@Inv, @Findings=N'Driver shortage', @CompletedAtUtc=@Dt;\n"+RC+"\n"
      "EXEC inc.usp_CreateIncident @CategoryCode='DELAYED_DELIVERY', @Title=N'Late 2', @Severity='HIGH', @MerchantId=@Mer, @OccurredAtUtc=@Dt, @ReportedAtUtc=@Dt, @IncidentId=@Act2 OUTPUT;\n"
      "EXEC inc.usp_StartInvestigation @IncidentId=@Act2, @LeadEmployeeId=@Lead, @StartedAtUtc=@Dt, @InvestigationId=@Inv OUTPUT;\nEXEC inc.usp_CompleteInvestigation @InvestigationId=@Inv, @Findings=N'Driver shortage', @CompletedAtUtc=@Dt;\nEXEC inc.usp_SetPrimaryRootCause @IncidentId=@Act2, @RootCauseCode='RC-DRIVER-DELAY';",
      "SET @Act = CONCAT('recurring=',CASE WHEN EXISTS (SELECT 1 FROM rpt.vw_RecurringIncidents WHERE RootCauseCode='RC-DRIVER-DELAY' AND MerchantId=@Mer AND IncidentCount>=2) THEN 1 ELSE 0 END);"),
]
write('database/incidents/incidents.sql', 'IN', 'Incident and root-cause management', inc)

# ---------- Phase 6: deliveries ----------
DEL = ("SET @Mer=(SELECT MerchantId FROM logi.Merchants WHERE MerchantCode='MER-0001');\n"
       "INSERT logi.Orders (OrderNumber,CustomerId,MerchantId,OrderedAt,PromisedDeliveryAt,OrderValueQAR) VALUES ('ORD-T1',@Cust,@Mer,'2026-03-01T06:00:00','2026-03-01T12:00:00',150.00);\n"
       "SET @Ord=SCOPE_IDENTITY();\nEXEC logi.usp_CreateDelivery @OrderId=@Ord, @DeliveryId=@Del OUTPUT;")
DASG = lambda at='2026-03-01T07:00:00': f"EXEC logi.usp_AssignDriver @DeliveryId=@Del, @DriverEmployeeId=@Drv, @AssignedByEmployeeId=@Lead, @AtUtc='{at}';"
DEV = lambda t, at, notes=None: f"EXEC logi.usp_RecordDeliveryEvent @DeliveryId=@Del, @EventType='{t}', @EventAtUtc='{at}'" + (f", @Notes=N'{notes}'" if notes else '') + ", @RecordedByEmployeeId=@Drv;"
DST = "SELECT @Act = CONCAT('status=',d.DeliveryStatus,';attempts=',d.AttemptCount,';order=',o.OrderStatus,';events=',(SELECT COUNT(*) FROM logi.DeliveryEvents WHERE DeliveryId=@Del)) FROM logi.Deliveries d JOIN logi.Orders o ON o.OrderId=d.OrderId WHERE d.DeliveryId=@Del;"
dl = [
 scen('DL-01','Happy path: assign, out for delivery, delivered','status=DELIVERED;attempts=1;order=DELIVERED;events=3', DEL+"\n"+DASG()+"\n"+DEV('OUT_FOR_DELIVERY','2026-03-01T08:00:00')+"\n"+DEV('DELIVERED','2026-03-01T11:00:00'), DST),
 scen('DL-02','Delivering without going out for delivery rejected','ERR 50822', DEL+"\n"+DASG()+"\n"+DEV('DELIVERED','2026-03-01T11:00:00')),
 scen('DL-03','Failure without a reason rejected','ERR 50823', DEL+"\n"+DASG()+"\n"+DEV('OUT_FOR_DELIVERY','2026-03-01T08:00:00')+"\n"+DEV('FAILED','2026-03-01T09:00:00')),
 scen('DL-04','Failed attempt then successful retry counts two attempts','status=DELIVERED;attempts=2;order=DELIVERED;events=5',
      DEL+"\n"+DASG()+"\n"+DEV('OUT_FOR_DELIVERY','2026-03-01T08:00:00')+"\n"+DEV('FAILED','2026-03-01T09:00:00','Customer not reachable')+"\n"+DEV('OUT_FOR_DELIVERY','2026-03-01T10:00:00')+"\n"+DEV('DELIVERED','2026-03-01T11:00:00'), DST),
 scen('DL-05','Non-driver cannot be assigned to a delivery','ERR 50812', DEL+"\nEXEC logi.usp_AssignDriver @DeliveryId=@Del, @DriverEmployeeId=@Agent, @AtUtc='2026-03-01T07:00:00';"),
 scen('DL-06','Event earlier than the previous event rejected','ERR 50824', DEL+"\n"+DASG()+"\n"+DEV('OUT_FOR_DELIVERY','2026-03-01T06:00:00')),
 scen('DL-07','Second delivery for the same order rejected','ERR 50802', DEL+"\nEXEC logi.usp_CreateDelivery @OrderId=@Ord, @DeliveryId=@Del OUTPUT;"),
 scen('DL-08','Delivery after FAILED without retry rejected','ERR 50822', DEL+"\n"+DASG()+"\n"+DEV('OUT_FOR_DELIVERY','2026-03-01T08:00:00')+"\n"+DEV('FAILED','2026-03-01T09:00:00','Wrong address')+"\n"+DEV('DELIVERED','2026-03-01T10:00:00')),
 scen('DL-09','Assignment of a finished delivery rejected','ERR 50813', DEL+"\n"+DASG()+"\n"+DEV('OUT_FOR_DELIVERY','2026-03-01T08:00:00')+"\n"+DEV('DELIVERED','2026-03-01T11:00:00')+"\n"+DASG('2026-03-01T12:00:00')),
 scen('DL-10','Merchant performance view reconciles (late delivery counted)','diff=0;late>=1',
      DEL+"\n"+DASG()+"\n"+DEV('OUT_FOR_DELIVERY','2026-03-01T08:00:00')+"\n"+DEV('DELIVERED','2026-03-01T13:00:00'),
      "SET @Act = CONCAT('diff=',(SELECT Deliveries FROM rpt.vw_DeliveryPerformanceByMerchant WHERE MerchantCode='MER-0001') - (SELECT COUNT(*) FROM logi.Deliveries d JOIN logi.Orders o ON o.OrderId=d.OrderId WHERE o.MerchantId=@Mer),';late>=',CASE WHEN (SELECT DeliveredLate FROM rpt.vw_DeliveryPerformanceByMerchant WHERE MerchantCode='MER-0001')>=1 THEN 1 ELSE 0 END);"),
]
write('database/deliveries/deliveries.sql', 'DL', 'Merchant and delivery operations', dl)

# ---------- Integration: the brief's end-to-end journey ----------
journey = (DEL.replace("'ORD-T1'","'ORD-IT1'") + "\n" +
  "EXEC crm.usp_CreateServiceCase @CustomerId=@Cust, @CategoryCode='DELAYED_ORDER', @PriorityCode='MEDIUM', @Subject=N'Order not delivered', @OrderId=@Ord, @CreatedByEmployeeId=@Agent, @CreatedAtUtc='2026-03-01T08:00:00', @CaseId=@CaseId OUTPUT, @CaseSLAId=@SlaId OUTPUT;\n"
  + trans('OPEN','2026-03-01T08:10:00') + "\n" + ASG('@Agent','2026-03-01T08:05:00') + "\n" + comm('2026-03-01T08:20:00','2026-03-01T08:20:00') + "\n"
  + DASG('2026-03-01T08:10:00') + "\n" + DEV('OUT_FOR_DELIVERY','2026-03-01T08:30:00') + "\n" + DEV('FAILED','2026-03-01T09:30:00','Customer not reachable') + "\n"
  + pause('2026-03-01T10:00:00','APPROVED','2026-03-01T10:30:00','2026-03-01T12:00:00') + "\n"
  + "EXEC inc.usp_CreateIncident @CategoryCode='FAILED_DELIVERY', @Title=N'Customer unreachable on delivery', @Severity='MEDIUM', @MerchantId=@Mer, @DeliveryId=@Del, @OccurredAtUtc='2026-03-01T09:30:00', @ReportedAtUtc='2026-03-01T10:00:00', @IncidentId=@Inc OUTPUT;\n"
  "EXEC inc.usp_LinkIncidentCase @IncidentId=@Inc, @CaseId=@CaseId, @AtUtc='2026-03-01T10:05:00';\n"
  "EXEC inc.usp_StartInvestigation @IncidentId=@Inc, @LeadEmployeeId=@Lead, @StartedAtUtc='2026-03-01T10:15:00', @InvestigationId=@Inv OUTPUT;\n"
  "EXEC inc.usp_CompleteInvestigation @InvestigationId=@Inv, @Findings=N'Phone number on order was incorrect', @CompletedAtUtc='2026-03-01T12:00:00';\n"
  "EXEC inc.usp_SetPrimaryRootCause @IncidentId=@Inc, @RootCauseCode='RC-ADDRESS-ERR';\nEXEC inc.usp_AddContributingFactor @IncidentId=@Inc, @FactorCode='CF-APP-DEFECT';\n"
  + ACT() + "\n" + ACTDONE.replace('2026-03-10T10:00:00','2026-03-01T12:30:00') + "\n"
  + DEV('OUT_FOR_DELIVERY','2026-03-01T12:40:00') + "\n" + DEV('DELIVERED','2026-03-01T12:50:00') + "\n"
  + trans('RESOLVED','2026-03-01T13:00:00','Phone corrected and order delivered') + "\n" + trans('CLOSED','2026-03-01T14:00:00') + "\n"
  + "EXEC inc.usp_CloseIncident @IncidentId=@Inc, @ClosedAtUtc='2026-03-01T14:30:00';")
it = [
 scen('IT-01','End-to-end journey: delivery problem -> case -> SLA -> assignment -> communication -> pause/resume -> incident -> root cause -> action -> resolve/close',
      'case=CLOSED;FR=MET;RES=MET;resDue=2026-03-02 10:00:00;pausedSec=7200;incident=CLOSED;linkedCases=1;delivery=DELIVERED;audit=1',
      journey, SLAROW(f"CONCAT('case=',{CASEST},';FR=',FirstResponseStatus,';RES=',ResolutionStatus,';resDue=',{CV('ResolutionDueAt')},';pausedSec=',ResolutionPausedSeconds,';incident=',(SELECT IncidentStatus FROM inc.Incidents WHERE IncidentId=@Inc),';linkedCases=',(SELECT COUNT(*) FROM inc.IncidentCases WHERE IncidentId=@Inc),';delivery=',(SELECT DeliveryStatus FROM logi.Deliveries WHERE DeliveryId=@Del),';audit=',CASE WHEN (SELECT COUNT(*) FROM audit.CaseEvents WHERE CaseId=@CaseId)>0 THEN 1 ELSE 0 END)")),
 scen('IT-02','A rejected operation leaves SLA state and audit trail unchanged (failure atomicity for validation failures)','err=50205;hist=1;changeEvents=0',
      new(S0, fr='2026-03-01T08:20:00')+"\n"+inspol('T-INACTIVE', active=0)+"\nBEGIN TRY\n"+chg('2026-03-01T10:00:00')+"\nEND TRY\nBEGIN CATCH\n    SET @N = ERROR_NUMBER();\nEND CATCH;",
      "SET @Act = CONCAT('err=',@N,';hist=',(SELECT COUNT(*) FROM sla.CaseSLAPolicyHistory WHERE CaseSLAId=@SlaId),';changeEvents=',(SELECT COUNT(*) FROM audit.CaseEvents WHERE CaseSLAId=@SlaId AND EventType='SLA_POLICY_CHANGED'));"),
]
write('integration/end_to_end.sql', 'IT', 'Integration', it)

# ---------- Reporting reconciliation ----------
rp = [
 scen('RP-01','Compliance view first-response counts reconcile to base tables (MEDIUM)','diff=0',
      new(S0, fr='2026-03-01T08:20:00')+"\n"+new(S0,cid='@Case2',sid='@Sla2')+"\nEXEC sla.usp_EvaluateCaseSLABreaches @CaseSLAId=@Sla2, @AsOfUtc='2026-03-01T09:30:00';",
      "SET @Act = CONCAT('diff=',(SELECT FirstResponseMet+FirstResponseMissed FROM rpt.vw_SLAComplianceByPriority WHERE PriorityCode='MEDIUM') - (SELECT COUNT(*) FROM sla.CaseSLAs cs JOIN crm.ServiceCases c ON c.CaseId=cs.CaseId JOIN crm.CasePriorities p ON p.PriorityId=c.PriorityId WHERE p.PriorityCode='MEDIUM' AND cs.FirstResponseStatus IN ('MET','MET_LATE','BREACHED')));"),
 scen('RP-02','Detail view has exactly one row per case (no join fan-out)','diff=0', new(S0, fr='2026-03-01T08:20:00')+"\n"+pause('2026-03-01T10:00:00','APPROVED','2026-03-01T11:00:00','2026-03-01T12:00:00'),
      "SET @Act = CONCAT('diff=',(SELECT COUNT(*) FROM rpt.vw_CaseSLADetail) - (SELECT COUNT(*) FROM crm.ServiceCases));"),
 scen('RP-03','Business-time durations in the detail view are exact','frBizSec=1200;resBizSec=10800',
      new(S0, fr='2026-03-01T08:20:00')+"\n"+resolve('2026-03-01T08:30:00','2026-03-01T11:00:00'),
      "SELECT @Act = CONCAT('frBizSec=',FirstResponseBusinessSeconds,';resBizSec=',ResolutionBusinessSeconds) FROM rpt.vw_CaseSLADetail WHERE CaseId=@CaseId;"),
 scen('RP-04','Resolution business seconds exclude approved pause time','resBizSec=7200',
      new(S0, fr='2026-03-01T08:20:00')+"\n"+pause('2026-03-01T09:00:00','APPROVED','2026-03-01T09:30:00','2026-03-01T11:00:00')+"\n"+resolve('2026-03-01T08:30:00','2026-03-01T12:00:00'),
      "SELECT @Act = CONCAT('resBizSec=',ResolutionBusinessSeconds) FROM rpt.vw_CaseSLADetail WHERE CaseId=@CaseId;"),
]
write('reporting/reporting_reconciliation.sql', 'RP', 'Reporting reconciliation', rp)


# ---------- NEW: reporting fact views / KPI definitions (group RF) ----------
D_OUT = "EXEC logi.usp_RecordDeliveryEvent @DeliveryId=@Del, @EventType='OUT_FOR_DELIVERY', @EventAtUtc='2026-03-01T08:00:00', @RecordedByEmployeeId=@Drv;"
FD = lambda cols: f"SELECT @Act = CONCAT({cols}) FROM rpt.vw_FactDelivery WHERE DeliveryId=@Del;"
ACTSQL = lambda var, typ, desc: f"EXEC inc.usp_CreateIncidentAction @IncidentId=@Inc, @ActionType='{typ}', @Description=N'{desc}', @OwnerEmployeeId=@Lead, @DueDate='2000-01-01', @ActionId={var} OUTPUT;"
MPRI = "(SELECT COUNT(*) FROM sla.CaseSLAs cs JOIN crm.ServiceCases c ON c.CaseId=cs.CaseId JOIN crm.CasePriorities p ON p.PriorityId=c.PriorityId WHERE p.PriorityCode='MEDIUM' AND cs.ResolutionStatus='%s')"
BK = lambda dk: f"ISNULL((SELECT SUM(OpenBacklogCases) FROM rpt.vw_BacklogDaily WHERE DateKey={dk}),0)"
rf = [
 scen('RF-01','Delivered late: success flag set, on-time flag NOT set, lateness measured','delivered=1;onTime=0;late=1;lateMin=60.0;attempts=1',
      DEL+"\n"+DASG()+"\n"+D_OUT+"\n"+DEV('DELIVERED','2026-03-01T13:00:00'),
      FD("'delivered=',IsDelivered,';onTime=',IsOnTime,';late=',IsLateDelivered,';lateMin=',ISNULL(CAST(LateMinutes AS varchar(20)),'NULL'),';attempts=',AttemptCount")),
 scen('RF-02','Delivered exactly at the promised time counts as on time','delivered=1;onTime=1;late=0;lateMin=NULL',
      DEL+"\n"+DASG()+"\n"+D_OUT+"\n"+DEV('DELIVERED','2026-03-01T12:00:00'),
      FD("'delivered=',IsDelivered,';onTime=',IsOnTime,';late=',IsLateDelivered,';lateMin=',ISNULL(CAST(LateMinutes AS varchar(20)),'NULL')")),
 scen('RF-03','Failed delivery is an eligible completed outcome but never on time','eligible=1;delivered=0;onTime=0;failed=1;failedAttempts=1',
      DEL+"\n"+DASG()+"\n"+D_OUT+"\n"+DEV('FAILED','2026-03-01T09:00:00','Customer not reachable'),
      FD("'eligible=',IsEligibleCompleted,';delivered=',IsDelivered,';onTime=',IsOnTime,';failed=',IsFailedOrReturned,';failedAttempts=',FailedAttemptCount")),
 scen('RF-04','In-flight delivery is excluded from the on-time denominator','eligible=0;onTime=0;status=OUT_FOR_DELIVERY',
      DEL+"\n"+DASG()+"\n"+D_OUT, FD("'eligible=',IsEligibleCompleted,';onTime=',IsOnTime,';status=',DeliveryStatus")),
 scen('RF-05','Merchant on-time KPI columns reconcile to base tables','diffOnTime=0;diffElig=0',
      DEL+"\n"+DASG()+"\n"+D_OUT+"\n"+DEV('DELIVERED','2026-03-01T13:00:00'),
      "SET @Act = CONCAT('diffOnTime=',(SELECT OnTimeDeliveries FROM rpt.vw_DeliveryPerformanceByMerchant WHERE MerchantCode='MER-0001') - (SELECT COUNT(*) FROM logi.Deliveries d JOIN logi.Orders o ON o.OrderId=d.OrderId WHERE o.MerchantId=@Mer AND d.DeliveryStatus='DELIVERED' AND d.DeliveredAt<=d.PromisedAt),';diffElig=',(SELECT EligibleCompletedDeliveries FROM rpt.vw_DeliveryPerformanceByMerchant WHERE MerchantCode='MER-0001') - (SELECT COUNT(*) FROM logi.Deliveries d JOIN logi.Orders o ON o.OrderId=d.OrderId WHERE o.MerchantId=@Mer AND d.DeliveryStatus IN ('DELIVERED','FAILED','RETURNED')));"),
 scen('RF-06','Action overdue only while open; completed-late action is not overdue','a1Overdue=1;a1DaysPositive=1;a2Overdue=0;a2CompletedLate=1',
      INCNEW+"\n"+ACTSQL('@Aid','CORRECTIVE','Open action past due')+"\n"+ACTSQL('@Act2','PREVENTIVE','Completed action past due')+"\nEXEC inc.usp_CompleteIncidentAction @ActionId=@Act2, @CompletedAtUtc='2026-03-10T10:00:00';",
      "SELECT @Act = CONCAT('a1Overdue=',a1.IsOverdue,';a1DaysPositive=',CASE WHEN a1.DaysOverdue > 0 THEN 1 ELSE 0 END,';a2Overdue=',a2.IsOverdue,';a2CompletedLate=',a2.IsCompletedLate) FROM rpt.vw_FactAction a1, rpt.vw_FactAction a2 WHERE a1.ActionId=@Aid AND a2.ActionId=@Act2;"),
 scen('RF-07','Incident fact has no fan-out: 3 cases and 2 factors give 1 row with correct counts and 2 bridge rows','rows=1;cases=3;factors=2;bridge=2',
      INCNEW+"\n"+new(S0)+"\n"+new(S0,cid='@Case2',sid='@Sla2')+"\n"+new(S0,cid='@Act2',sid='@Aid')
      +"\nEXEC inc.usp_LinkIncidentCase @IncidentId=@Inc, @CaseId=@CaseId, @AtUtc='2026-03-01T09:00:00';\nEXEC inc.usp_LinkIncidentCase @IncidentId=@Inc, @CaseId=@Case2, @AtUtc='2026-03-01T09:00:00';\nEXEC inc.usp_LinkIncidentCase @IncidentId=@Inc, @CaseId=@Act2, @AtUtc='2026-03-01T09:00:00';"
      +"\nEXEC inc.usp_AddContributingFactor @IncidentId=@Inc, @FactorCode='CF-TRAFFIC';\nEXEC inc.usp_AddContributingFactor @IncidentId=@Inc, @FactorCode='CF-WEATHER';",
      "SELECT @Act = CONCAT('rows=',(SELECT COUNT(*) FROM rpt.vw_FactIncident WHERE IncidentId=@Inc),';cases=',f.AffectedCaseCount,';factors=',f.ContributingFactorCount,';bridge=',(SELECT COUNT(*) FROM rpt.vw_BridgeIncidentFactor WHERE IncidentId=@Inc)) FROM rpt.vw_FactIncident f WHERE f.IncidentId=@Inc;"),
 scen('RF-08','Investigation status: none started','inv=NOT_STARTED;status=OPEN', INCNEW, "SELECT @Act = CONCAT('inv=',InvestigationStatus,';status=',IncidentStatus) FROM rpt.vw_FactIncident WHERE IncidentId=@Inc;"),
 scen('RF-09','Investigation status: started, then completed','started=IN_PROGRESS;done=COMPLETED',
      INCNEW+"\nEXEC inc.usp_StartInvestigation @IncidentId=@Inc, @LeadEmployeeId=@Lead, @StartedAtUtc='2026-03-01T07:30:00', @InvestigationId=@Inv OUTPUT;",
      "SET @Act = CONCAT('started=',(SELECT InvestigationStatus FROM rpt.vw_FactIncident WHERE IncidentId=@Inc),';done=COMPLETED');"),
 scen('RF-10','Resolution KPI: late and breached stay distinct and reconcile (MEDIUM)','diffLate=0;diffBreached=0;disjoint=0;diffOpen=0',
      new(S0, fr='2026-03-01T08:20:00')+"\n"+resolve('2026-03-01T08:30:00','2026-03-02T10:00:00')+"\n"+new(S0, cid='@Case2', sid='@Sla2', fr='2026-03-01T08:20:00')+"\nEXEC sla.usp_EvaluateCaseSLABreaches @CaseSLAId=@Sla2, @AsOfUtc='2026-03-02T08:30:00';",
      "SET @Act = CONCAT('diffLate=',(SELECT ResolutionLate FROM rpt.vw_SLAComplianceByPriority WHERE PriorityCode='MEDIUM') - " + MPRI % 'MET_LATE' + ",';diffBreached=',(SELECT ResolutionBreached FROM rpt.vw_SLAComplianceByPriority WHERE PriorityCode='MEDIUM') - " + MPRI % 'BREACHED' + ",';disjoint=',(SELECT ResolutionMissed - ResolutionLate - ResolutionBreached FROM rpt.vw_SLAComplianceByPriority WHERE PriorityCode='MEDIUM'),';diffOpen=',(SELECT OpenResolutionBreaches FROM rpt.vw_SLAComplianceByPriority WHERE PriorityCode='MEDIUM') - (SELECT COUNT(*) FROM sla.CaseSLABreaches b JOIN sla.CaseSLAs cs ON cs.CaseSLAId=b.CaseSLAId JOIN crm.ServiceCases c ON c.CaseId=cs.CaseId JOIN crm.CasePriorities p ON p.PriorityId=c.PriorityId WHERE p.PriorityCode='MEDIUM' AND b.BreachType='RESOLUTION' AND b.BreachStatus='OPEN'));"),
 scen('RF-11','Date dimension: weekend, working day, holiday flag, row count','fri=0;sun=1;nationalDayHoliday=1;rows=1461', "SET @N = 0;",
      "SET @Act = CONCAT('fri=',(SELECT IsWorkingDay FROM rpt.vw_DimDate WHERE DateKey=20260306),';sun=',(SELECT IsWorkingDay FROM rpt.vw_DimDate WHERE DateKey=20260308),';nationalDayHoliday=',(SELECT IsHoliday FROM rpt.vw_DimDate WHERE DateKey=20261218),';rows=',(SELECT COUNT(*) FROM rpt.vw_DimDate));"),
 scen('RF-12','Backlog history is reconstructed from status history (open Mar 1-2, resolved Mar 3)','d0301=1;d0302=1;d0303=0',
      f"SET @N = {BK(20260301)};\nSET @H1 = {BK(20260302)};\nSET @H2 = {BK(20260303)};\n"+new(S0)+"\n"+resolve('2026-03-01T08:30:00','2026-03-03T10:00:00'),
      f"SET @Act = CONCAT('d0301=',{BK(20260301)} - @N,';d0302=',{BK(20260302)} - @H1,';d0303=',{BK(20260303)} - @H2);"),
 scen('RF-13','Detail view exposes assignee and unassigned flag without fan-out','before=1;after=0;assignee=EMP-0001;rows=1',
      new(S0)+"\nSELECT @N = IsUnassigned FROM rpt.vw_CaseSLADetail WHERE CaseId=@CaseId;\n"+ASG('@Agent','2026-03-01T08:05:00'),
      "SET @Act = CONCAT('before=',@N,';after=',(SELECT IsUnassigned FROM rpt.vw_CaseSLADetail WHERE CaseId=@CaseId),';assignee=',(SELECT CurrentAssigneeNumber FROM rpt.vw_CaseSLADetail WHERE CaseId=@CaseId),';rows=',(SELECT COUNT(*) FROM rpt.vw_CaseSLADetail WHERE CaseId=@CaseId));"),
]
write('reporting/reporting_fact_views.sql', 'RF', 'Reporting fact views and KPI definitions', rf)
print("modules generated")
