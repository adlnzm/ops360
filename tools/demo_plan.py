"""Deterministic demo-data PLAN + independent SLA simulation (no SQL emitted here).
All randomness uses a fixed seed; the generated SQL contains only constants.
The simulator mirrors the documented engine semantics (docs/BUSINESS_RULES.md) so expected outcomes can be
compared with what the real stored procedures produce after loading (see scripts/Validate-DemoData.sql)."""
import random, datetime as dt, collections
from reference_model import add, bsec, D, working, paused as paused_union

rng = random.Random(20261109)
NOW = D("2026-11-09 09:00:00")           # fixed demo 'as of' instant (Mon 12:00 Qatar). Never uses the real clock.
FRT = {'CRITICAL': 15, 'HIGH': 30, 'MEDIUM': 60, 'LOW': 240}
RST = {'CRITICAL': 240, 'HIGH': 480, 'MEDIUM': 780, 'LOW': 1560}
POLCODE = {'CRITICAL': 'POL-CRIT-V1', 'HIGH': 'POL-HIGH-V1', 'MEDIUM': 'POL-MED-V1', 'LOW': 'POL-LOW-V1'}
AGENTS = ['EMP-0001', 'EMP-0002', 'EMP-0005', 'EMP-0006', 'EMP-0007', 'EMP-0008']
LEADS = ['EMP-0003', 'EMP-0009']; MGR = 'EMP-0004'; SYSTEM = 'EMP-SYSTEM'
DRIVERS = ['EMP-D001', 'EMP-D002', 'EMP-D003', 'EMP-D004', 'EMP-D005']
TRANS = {(1,2),(1,3),(1,7),(2,3),(2,4),(2,5),(2,7),(3,2),(3,4),(3,5),(3,7),(4,3),(4,5),(4,7),(5,6),(5,8),(8,3),(8,4),(8,5),(8,7)}
SID = {'NEW':1,'OPEN':2,'IN_PROGRESS':3,'PENDING_CUSTOMER':4,'RESOLVED':5,'CLOSED':6,'CANCELLED':7,'REOPENED':8}
CATS = [('DELAYED_ORDER',35),('FAILED_DELIVERY',20),('MERCHANT_ISSUE',12),('DRIVER_ISSUE',8),('COMMUNICATION',10),('COMPLAINT',15)]
SUBJ = {'DELAYED_ORDER':'Order has not arrived','FAILED_DELIVERY':'Delivery attempt failed','MERCHANT_ISSUE':'Merchant sent wrong or missing items',
        'DRIVER_ISSUE':'Driver conduct or assignment problem','COMMUNICATION':'No updates received about my order','COMPLAINT':'General service complaint'}
RESP = ["Thank you for contacting us. We are reviewing your delivery and will update you shortly.",
        "We have checked your order with the merchant and the driver and are arranging a solution.",
        "Apologies for the inconvenience. Your case is now with our delivery team for investigation.",
        "We have contacted the driver and will confirm a new delivery slot within the hour."]
NOTICE = ["Your case has been resolved. Please reply here if anything is still outstanding.",
          "We have completed our review and issued the agreed remedy for your order."]
INBOUND = ["Where is my order? It was promised earlier today.", "Please update me, I have been waiting a long time.",
           "The driver called the wrong number, please contact me again.", "Thanks, that works for me."]
PAUSE_REASONS = ["Awaiting customer confirmation of delivery address", "Waiting for merchant to confirm stock availability",
                 "Awaiting proof of delivery from the driver", "Customer asked to be contacted tomorrow"]
FAIL_REASONS = ["Customer not reachable at the delivery address", "Incorrect or incomplete address", "Customer refused the delivery", "Access to building denied"]

bt = lambda t, m: add(t, int(round(m * 60)))
wall = lambda t, m: t + dt.timedelta(seconds=int(round(m * 60)))
def wchoice(pairs): return rng.choices([p[0] for p in pairs], [p[1] for p in pairs])[0]
def prio_pick(w=(8, 22, 45, 25)): return rng.choices(['CRITICAL','HIGH','MEDIUM','LOW'], w)[0]
def pick_t0(lo, hi):
    lo, hi = D(lo + " 00:00:00"), D(hi + " 00:00:00")
    while True:
        d = lo + dt.timedelta(days=rng.randint(0, (hi - lo).days))
        if working(d.date()): break
    return dt.datetime.combine(d.date(), dt.time(4, 0)) + dt.timedelta(minutes=rng.randrange(0, 12 * 60 + 30, 5))

def build_case(s):
    """One attempt. Returns plan dict or None when constraints are not satisfiable."""
    prio = s['prio']; frt, rst = FRT[prio], RST[prio]
    t0 = s['t0']() if callable(s['t0']) else s['t0']
    st = s['status']; ev = []
    E = lambda t, rank, kind, **d: ev.append((t, rank, kind, d))
    frdue = bt(t0, frt)
    pol = s.get('policy'); rs_eff = pol['rs'] if pol else rst
    agent = rng.choice(AGENTS); cur_agent = agent; lead = rng.choice(LEADS)
    p = dict(spec=s, t0=t0, prio=prio, status=st, rs_eff=rs_eff, comms=[], pauses=[], assigns=0)
    assigned = st != 'NEW' and not (st == 'CANCELLED' and s.get('cancel_kind') == 'early_unassigned')
    last = t0; ot = None
    # ---- assignment / open
    if assigned:
        a1 = bt(t0, rng.uniform(2, min(12, frt * 0.6))); E(a1, 1, 'assign', emp=agent, by=lead, reason='Initial routing'); last = max(last, a1); p['assigns'] += 1
    if st not in ('NEW', 'CANCELLED') or (st == 'CANCELLED' and s.get('cancel_kind') == 'after_response'):
        ot = bt(a1, rng.uniform(1, 10)); E(ot, 2, 'trans', to='OPEN', by=agent, note=None); last = max(last, ot)
    # ---- first response and non-qualifying communications
    n = [0]
    def C(t, ch, typ, dire, emp, auto, outcome, body, q):
        n[0] += 1
        p['comms'].append(dict(t=t, q=q)); E(t, 3, 'comm', ch=ch, typ=typ, dire=dire, emp=emp, auto=auto, outcome=outcome, body=body, ref=n[0])
    if rng.random() < s.get('p_in', 0.25): C(t0, rng.choice(['EMAIL','WHATSAPP','PORTAL']), 'CUSTOMER_MESSAGE', 'IN', None, 0, None, rng.choice(INBOUND[:3]), False)
    if rng.random() < s.get('p_ack', 0.2): C(bt(t0, 1), rng.choice(['EMAIL','PORTAL']), 'AUTO_ACK', 'OUT', None, 1, None, 'Your request has been received and a reference was created.', False)
    resp = None; want = s['fr']
    if want == 'MET': resp = bt(t0, frt * rng.uniform(0.25, 0.95))
    elif want == 'LATE': resp = bt(frdue, rng.uniform(10, {'CRITICAL': 25, 'HIGH': 50}.get(prio, 150)))
    if assigned and (want == 'NONE' and s.get('call', True) or rng.random() < s.get('p_call', 0.1)):
        tc = bt(t0, frt * 0.5 + 3)
        if resp is None or tc < resp: C(tc, 'PHONE', 'CALL', 'OUT', agent, 0, 'UNANSWERED', 'Call attempt - no answer', False)
    if resp is not None:
        kind = rng.random()
        if kind < 0.6: C(resp, 'EMAIL', 'RESPONSE', 'OUT', agent, 0, None, rng.choice(RESP), True)
        elif kind < 0.8: C(resp, 'WHATSAPP', 'RESPONSE', 'OUT', agent, 0, None, rng.choice(RESP), True)
        else: C(resp, 'PHONE', 'CALL', 'OUT', agent, 0, 'ANSWERED', 'Call with customer', True)
        last = max(last, resp)
    # ---- policy change (after FR met, early)
    if pol:
        if resp is None: return None
        tc_ = bt(max(resp, ot or t0), rng.uniform(5, 40))
        E(tc_, 4, 'policy', code=pol['code'], by=lead); last = max(last, tc_)
    # ---- reassign / escalate
    if assigned and s.get('reassign'):
        ra = bt(max(ot or t0, last), rng.uniform(15, 100)); new = rng.choice([a for a in AGENTS if a != agent])
        E(ra, 1, 'assign', emp=new, by=lead, reason='Workload rebalancing'); cur_agent = new; last = max(last, ra); p['assigns'] += 1
    if assigned and s.get('escalate'):
        ea = bt(max(ot or t0, last), rng.uniform(10, 80)); to = rng.choice(LEADS + [MGR])
        E(ea, 1, 'escalate', to=to, by=cur_agent, reason='Customer escalation - SLA at risk'); cur_agent = to; last = max(last, ea); p['assigns'] += 1
    # ---- pauses (resolution clock)
    ints = []; due0 = add(t0, rs_eff * 60); open_pause = False
    def pause(kind, start, mult=1.0):
        nonlocal last, open_pause
        req = bt(start, rng.uniform(0, 10)); dec = bt(req, rng.uniform(5, 45)); r = rng.choice(PAUSE_REASONS)
        cur_due = add(t0, rs_eff * 60 + (paused_union(ints) if ints else 0))
        if req >= cur_due: return None
        d = dict(kind=kind, start=start, req=req, dec=dec, resume=None)
        E(req, 5, 'preq', start=start, reason=r, by=cur_agent, k=len(p['pauses']))
        if kind in ('completed', 'open'): E(dec, 6, 'papprove', by=lead, k=len(p['pauses']))
        if kind == 'rejected': E(dec, 6, 'preject', by=lead, k=len(p['pauses']))
        if kind == 'completed':
            e = bt(dec, rng.uniform(60, 300) * mult); d['resume'] = e; E(e, 7, 'presume', by=lead, k=len(p['pauses'])); ints.append((start, e)); last = max(last, e)
        else: last = max(last, req if kind == 'pending' else dec)
        if kind == 'open': open_pause = True
        p['pauses'].append(d); return d
    pk = s.get('pauses', [])
    base = None
    if pk:
        s1 = max(bt(t0, rst * rng.uniform(0.10, 0.40)), bt(ot or t0, 5))
        for i, k in enumerate(pk):
            if i == 0: d = pause(k if k != 'seq' else 'completed', s1)
            elif k == 'overlap': d = pause('completed', bt(p['pauses'][0]['start'], rng.uniform(20, 50)), 1.0)
            elif k == 'seq': d = pause('completed', bt(p['pauses'][0]['resume'], rng.uniform(20, 60)), 0.5)
            else: d = pause(k, bt(last, rng.uniform(10, 30)))
            if d is None: return None
    # ---- status path and resolution / cancellation
    R = cancel = None
    if st == 'IN_PROGRESS':
        ip = bt(ot, rng.uniform(15, 90)); E(ip, 8, 'trans', to='IN_PROGRESS', by=cur_agent, note=None); last = max(last, ip)
    if st == 'PENDING_CUSTOMER':
        pc = bt(max(p['pauses'][-1]['start'] if p['pauses'] else ot, ot), rng.uniform(0, 8)); E(pc, 8, 'trans', to='PENDING_CUSTOMER', by=cur_agent, note='Waiting for customer response'); last = max(last, pc)
    if st in ('RESOLVED', 'CLOSED', 'REOPENED'):
        if rng.random() < 0.5:
            ip = bt(ot, rng.uniform(15, 90)); E(ip, 8, 'trans', to='IN_PROGRESS', by=cur_agent, note=None); last = max(last, ip)
        Ptot = paused_union(ints) if ints else 0
        due_eff = add(t0, rs_eff * 60 + Ptot); lo = bt(last, 10)
        if s['res'] == 'MET':
            if bsec(lo, due_eff) < 20 * 60: return None
            R = add(lo, int(bsec(lo, due_eff) * rng.uniform(0.15, 0.9)))
        else: R = bt(max(due_eff, lo), rng.uniform(20, {'CRITICAL': 120}.get(prio, 240)))
        if R > NOW - dt.timedelta(minutes=90): return None
        E(R, 9, 'trans', to='RESOLVED', by=cur_agent, note='Issue resolved: delivery corrected and customer informed'); last = R
        if rng.random() < s.get('p_notice', 0.5): C(bt(R, 5), 'EMAIL', 'RESPONSE', 'OUT', cur_agent, 0, None, rng.choice(NOTICE), True)
        if rng.random() < s.get('p_thanks', 0.2): C(bt(R, 30), 'EMAIL', 'CUSTOMER_MESSAGE', 'IN', None, 0, None, INBOUND[3], False)
        if st == 'CLOSED':
            cl = bt(R, rng.uniform(60, 600)); E(cl, 10, 'trans', to='CLOSED', by=cur_agent, note=None); p['closed_at'] = cl
        if st == 'REOPENED':
            ci = bt(R, rng.uniform(300, 1200)); C(ci, 'EMAIL', 'CUSTOMER_MESSAGE', 'IN', None, 0, None, 'The problem has come back, please reopen my case.', False)
            E(bt(ci, 5), 10, 'trans', to='REOPENED', by=cur_agent, note='Customer reported the problem again'); p['reopen_at'] = bt(ci, 5)
    if st == 'CANCELLED':
        k = s['cancel_kind']
        if k in ('early', 'early_unassigned'): cancel = bt(t0, rng.uniform(5, frt * 0.8 + 2))
        elif k == 'after_response': cancel = bt(max(resp, last) if resp else last, rng.uniform(20, 120))
        elif k == 'after_breach': cancel = bt(frdue, rng.uniform(30, min(200, rst * 0.6 - frt)))
        E(cancel, 9, 'trans', to='CANCELLED', by=cur_agent if assigned else SYSTEM, note='Cancelled: duplicate or withdrawn by customer'); last = cancel
    if cancel is not None:   # nothing may be recorded on a case at/after its cancellation (comm proc rejects terminal cases)
        ev = [e for e in ev if not (e[2] == 'comm' and e[0] >= cancel)]; p['comms'] = [c for c in p['comms'] if c['t'] < cancel]
    p.update(R=R, cancel=cancel, open_pause=open_pause, resp=resp, frdue=frdue, ints=ints, events=sorted(ev, key=lambda x: (x[0], x[1])))
    if any(e[0] > NOW or e[0] < t0 for e in ev): return None
    return p

def simulate(p):
    """Independent expectation of SLA outcomes (strict '<' for breach, '<=' for met, as documented)."""
    t0, frt = p['t0'], FRT[p['prio']]; frdue = add(t0, frt * 60)
    q = [c['t'] for c in p['comms'] if c['q']]; qr = min(q) if q else None
    cancel, R = p['cancel'], p['R']
    if qr: fr = 'MET' if qr <= frdue else 'MET_LATE'
    elif cancel: fr = 'BREACHED' if frdue < cancel else 'NOT_APPLICABLE'
    else: fr = 'BREACHED' if frdue < NOW else 'PENDING'
    P = paused_union(p['ints']) if p['ints'] else 0
    if R: due = add(t0, p['rs_eff'] * 60 + P); res = 'MET' if R <= due else 'MET_LATE'
    elif cancel:
        due = add(t0, p['rs_eff'] * 60); res = 'BREACHED' if due < cancel else 'NOT_APPLICABLE'
    elif p['open_pause']: due = None; res = 'PENDING'
    else: due = add(t0, p['rs_eff'] * 60 + P); res = 'BREACHED' if due < NOW else 'PENDING'
    return dict(fr=fr, res=res, resdue=due, paused=P if R else None, breaches=int(fr in ('MET_LATE', 'BREACHED')) + int(res in ('MET_LATE', 'BREACHED')))

def build(s, tries=4000):
    for _ in range(tries):
        p = build_case(s)
        if not p: continue
        o = simulate(p)
        if s.get('want') and (o['fr'], o['res']) != s['want']: continue
        if s.get('fr_out') and o['fr'] != s['fr_out']: continue
        if s.get('res_out') and o['res'] != s['res_out']: continue
        p['sim'] = o; return p
    raise RuntimeError("could not satisfy spec: %r" % {k: v for k, v in s.items() if k != 't0'})
