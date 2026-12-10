"""Builds the full demo model (cases, orders/deliveries, incidents) from demo_plan. No SQL here."""
import collections, datetime as dt
from demo_plan import *

def make_cases():
    specs = []
    S = lambda **k: specs.append(k)
    def recent_new(pr):
        return lambda: NOW - dt.timedelta(minutes=rng.randint(5, max(6, min(int(FRT[pr] * 0.9), 290))))
    for pr in ['LOW'] * 6 + ['MEDIUM'] * 6 + ['HIGH'] * 3 + ['CRITICAL']:
        S(status='NEW', prio=pr, t0=recent_new(pr), fr='NONE', want=('PENDING', 'PENDING'), p_ack=0.6, p_in=0.6)
    for t in ['2026-11-08 05:00:00', '2026-11-08 05:30:00']:
        S(status='NEW', prio='MEDIUM', t0=D(t), fr='NONE', fr_out='BREACHED', p_ack=1.0, p_in=0.8)
    W = (3, 12, 50, 35)
    for st, nr, ns in (('OPEN', 24, 6), ('IN_PROGRESS', 24, 4)):
        for i in range(nr):
            fr = 'LATE' if rng.random() < 0.07 else 'MET'
            S(status=st, prio=prio_pick(W), t0=lambda: pick_t0('2026-11-03', '2026-11-08'), fr=fr, fr_out='MET_LATE' if fr == 'LATE' else 'MET', res_out='PENDING')
        for i in range(ns):
            fr = 'NONE' if i < 2 else 'MET'
            S(status=st, prio=prio_pick((0, 20, 50, 30)), t0=lambda: pick_t0('2026-10-18', '2026-11-02'), fr=fr, fr_out='BREACHED' if fr == 'NONE' else 'MET', res_out='BREACHED')
    for i in range(20):
        kind = ['open'] * 12 + ['pending'] * 4 + ['rejected'] * 4
        k = kind[i]
        if k == 'open':
            S(status='PENDING_CUSTOMER', prio=prio_pick((0, 15, 55, 30)), t0=lambda: pick_t0('2026-09-20', '2026-11-05'), fr='MET', fr_out='MET', res_out='PENDING',
              pauses=(['completed', 'open'] if i < 3 else ['open']))
        else:
            S(status='PENDING_CUSTOMER', prio=prio_pick((0, 15, 55, 30)), t0=lambda: pick_t0('2026-11-04', '2026-11-08'), fr='MET', fr_out='MET', res_out='PENDING', pauses=[k])
    r = []
    for st, n, lo, hi in (('REOPENED', 8, '2026-09-10', '2026-10-20'), ('RESOLVED', 40, '2026-10-12', '2026-11-05'), ('CLOSED', 134, '2026-08-16', '2026-10-25')):
        for i in range(n): r.append(dict(status=st, t0=(lambda lo=lo, hi=hi: pick_t0(lo, hi)), prio=prio_pick(), fr='MET', res='MET'))
    idx = list(range(len(r))); rng.shuffle(idx)
    for i in idx[0:10]: r[i]['fr'] = 'LATE'
    for j, i in enumerate(idx[12:36]): r[i]['pauses'] = ['completed'] if j < 20 else (['completed', 'seq'] if j < 22 else ['completed', 'overlap'])
    for i in idx[36:42]: r[i]['pauses'] = ['rejected']
    for j, i in enumerate(idx[42:48]):
        r[i]['prio'] = 'MEDIUM' if j < 4 else 'LOW'; r[i]['policy'] = dict(code='POL-HIGH-V1', rs=480) if j < 4 else dict(code='POL-MED-V1', rs=780)
    for i in idx[50:62]: r[i]['res'] = 'LATE'
    for x in r:
        x['fr_out'] = 'MET_LATE' if x['fr'] == 'LATE' else 'MET'; x['res_out'] = 'MET_LATE' if x['res'] == 'LATE' else 'MET'; x['p_notice'] = 0.4; x['p_thanks'] = 0.12
        specs.append(x)
    ck = ['early_unassigned'] * 7 + ['early'] * 6 + ['after_breach'] * 3 + ['after_response'] * 6
    for k in ck:
        pr = prio_pick((0, 20, 50, 30)) if k in ('after_breach', 'after_response') else prio_pick()
        if k == 'after_response': S(status='CANCELLED', cancel_kind=k, prio=pr if pr != 'CRITICAL' else 'MEDIUM', t0=lambda: pick_t0('2026-08-20', '2026-11-05'), fr='MET', fr_out='MET', res_out='NOT_APPLICABLE')
        elif k == 'after_breach': S(status='CANCELLED', cancel_kind=k, prio=pr if pr in ('MEDIUM', 'LOW', 'HIGH') else 'MEDIUM', t0=lambda: pick_t0('2026-08-20', '2026-11-05'), fr='NONE', fr_out='BREACHED', res_out='NOT_APPLICABLE')
        else: S(status='CANCELLED', cancel_kind=k, prio=pr, t0=lambda: pick_t0('2026-08-20', '2026-11-05'), fr='NONE', fr_out='NOT_APPLICABLE', res_out='NOT_APPLICABLE')
    elig = [s for s in specs if s['status'] not in ('NEW',) and not (s['status'] == 'CANCELLED' and s['cancel_kind'].startswith('early'))]
    ids = list(range(len(elig))); rng.shuffle(ids)
    for i in ids[:60]: elig[i]['reassign'] = True
    for i in ids[60:84]: elig[i]['escalate'] = True
    for s in specs: s['cat'] = wchoice(CATS)
    plans = [build(s) for s in specs]
    plans.sort(key=lambda p: p['t0'])
    for n, p in enumerate(plans, 1):
        p['n'] = n; p['cat'] = p['spec']['cat']; p['subject'] = 'DEMO-C%04d %s' % (n, SUBJ[p['cat']]); p['cust'] = None; p['order'] = None
    return plans

SCEN_Q = dict(ONTIME=77, LATE=35, FAILED_FINAL=14, RETURNED=8, RETURNED2=4, RETRY=12)
def delivery_timeline(kind, P):
    r = rng.uniform; ev = []; asg = []
    if kind == 'ONTIME': out1 = wall(P, -r(80, 150))
    else: out1 = wall(P, -r(40, 100))
    A = wall(out1, -r(30, 90)); O = wall(A, -r(20, 90))
    asg.append((A, None)); ev.append(('ASSIGNED', A, None)); ev.append(('OUT_FOR_DELIVERY', out1, None))
    fail = lambda t: rng.choice(FAIL_REASONS)
    if kind == 'ONTIME': ev.append(('DELIVERED', wall(out1, r(25, max(26, (P - out1).total_seconds() / 60 - 5))), None))
    elif kind == 'LATE': ev.append(('DELIVERED', max(wall(P, r(15, 240)), wall(out1, 20)), None))
    else:
        f1 = wall(out1, r(30, 120)); ev.append(('FAILED', f1, fail(0)))
        if kind == 'RETURNED': ev.append(('RETURNED', wall(f1, r(120, 600)), None))
        elif kind == 'RETURNED2':
            o2 = wall(f1, r(120, 360)); f2 = wall(o2, r(30, 90)); ev += [('OUT_FOR_DELIVERY', o2, None), ('FAILED', f2, fail(0)), ('RETURNED', wall(f2, r(120, 500)), None)]
        elif kind == 'RETRY':
            rd = wall(f1, r(10, 60)); asg.append((rd, 'REASSIGN')); o2 = wall(f1, r(120, 420)); ev += [('OUT_FOR_DELIVERY', o2, None), ('DELIVERED', wall(o2, r(30, 90)), None)]
    mx = max(e[1] for e in ev)
    lim = NOW - dt.timedelta(minutes=60)
    if mx > lim:
        sh = mx - lim; O, P = O - sh, P - sh
        ev = [(a, b - sh, c) for a, b, c in ev]; asg = [(a - sh, b) for a, b in asg]
    asg.sort(key=lambda x: x[0]); ev.sort(key=lambda x: (x[1], x[0] != 'ASSIGNED'))
    return dict(O=O, P=P, asg=asg, ev=ev, kind=kind)

def inflight(kind):
    r = rng.uniform
    if kind == 'OUT': out1 = NOW - dt.timedelta(minutes=r(20, 120)); A = wall(out1, -r(30, 90)); ev = [('ASSIGNED', A, None), ('OUT_FOR_DELIVERY', out1, None)]; P = NOW + dt.timedelta(minutes=r(30, 180))
    elif kind == 'ASSIGNED': A = NOW - dt.timedelta(minutes=r(10, 90)); ev = [('ASSIGNED', A, None)]; P = NOW + dt.timedelta(minutes=r(60, 240))
    else: A = None; ev = []; P = NOW + dt.timedelta(minutes=r(120, 300))
    O = (wall(A, -r(20, 60)) if A else NOW - dt.timedelta(minutes=r(5, 60)))
    return dict(O=O, P=P, asg=([(A, None)] if A else []), ev=ev, kind='INFLIGHT_' + kind)

def make_orders(plans):
    mer_w = [('MER-0001', 3), ('MER-0002', 2), ('MER-0003', 2), ('MER-0004', 1), ('MER-0005', 1), ('MER-0006', 1), ('MER-0007', 1), ('MER-0008', 1)]
    order_cats = ['FAILED_DELIVERY', 'MERCHANT_ISSUE', 'DRIVER_ISSUE', 'DELAYED_ORDER']
    pool = [p for p in plans if p['cat'] in order_cats]; rng.shuffle(pool); pool.sort(key=lambda p: order_cats.index(p['cat']))
    linked = pool[:150]; rng.shuffle(linked)
    rem = dict(SCEN_Q)
    pref = dict(FAILED_DELIVERY=['FAILED_FINAL', 'RETURNED', 'RETURNED2', 'RETRY', 'LATE'], DELAYED_ORDER=['LATE', 'RETRY', 'ONTIME'], MERCHANT_ISSUE=['ONTIME', 'LATE'], DRIVER_ISSUE=['ONTIME', 'LATE'])
    orders = []
    for p in linked:
        k = next((x for x in pref[p['cat']] if rem[x] > 0), None) or next(x for x in rem if rem[x] > 0); rem[k] -= 1
        P = p['t0'] - dt.timedelta(minutes=rng.uniform(30, 240)) if k != 'ONTIME' else p['t0'] - dt.timedelta(minutes=rng.uniform(120, 1200))
        tl = delivery_timeline(k, P); tl['case'] = p; tl['mer'] = wchoice(mer_w); orders.append(tl)
    for i in range(18):
        P = pick_t0('2026-08-20', '2026-11-06') + dt.timedelta(hours=rng.uniform(1, 3)); tl = delivery_timeline('ONTIME', P); tl['case'] = None; tl['mer'] = wchoice(mer_w); orders.append(tl)
    for k in ['OUT'] * 6 + ['ASSIGNED'] * 4 + ['PENDING'] * 2:
        tl = inflight(k); tl['case'] = None; tl['mer'] = wchoice(mer_w); orders.append(tl)
    orders.sort(key=lambda o: o['O'])
    drv = 0
    for n, o in enumerate(orders, 1):
        o['num'] = 'DEMO-ORD-%04d' % n; o['value'] = round(rng.uniform(35, 850), 2)
        o['cust'] = o['case']['cust'] if o['case'] and o['case']['cust'] else None
        if o['case']: o['case']['order'] = o
        o['drivers'] = []
        for a in o['asg']:
            d = DRIVERS[drv % 5]; drv += 1 if a[1] is None else 1; o['drivers'].append(d)
    return orders

IC = dict(DELAYED_ORDER='DELAYED_DELIVERY', FAILED_DELIVERY='FAILED_DELIVERY', MERCHANT_ISSUE='MERCHANT_ISSUE', DRIVER_ISSUE='DELAYED_DELIVERY', COMMUNICATION='COMM_FAILURE', COMPLAINT='SYSTEM')
RCMAP = dict(DELAYED_DELIVERY=['RC-DRIVER-DELAY', 'RC-DRIVER-DELAY', 'RC-MERCH-PREP'], FAILED_DELIVERY=['RC-ADDRESS-ERR', 'RC-COMM-FAIL', 'RC-ADDRESS-ERR'],
             MERCHANT_ISSUE=['RC-MERCH-PREP', 'RC-STOCK'], COMM_FAILURE=['RC-COMM-FAIL'], SYSTEM=['RC-SYSTEM'])
FACT = ['CF-PEAK-VOLUME', 'CF-WEATHER', 'CF-TRAFFIC', 'CF-STAFFING', 'CF-APP-DEFECT']
TITLES = dict(DELAYED_DELIVERY='Cluster of delayed deliveries', FAILED_DELIVERY='Repeated failed delivery attempts', MERCHANT_ISSUE='Merchant fulfilment problem', COMM_FAILURE='Customer notifications not delivered', SYSTEM='Case intake system issue')
ACTTXT = dict(CORRECTIVE=['Re-brief drivers on the delivery procedure', 'Contact affected customers and re-deliver orders', 'Correct the faulty merchant dispatch data'],
              PREVENTIVE=['Add address validation to the order intake form', 'Introduce standby drivers for peak hours', 'Agree merchant preparation-time targets and monitor weekly'])

def make_incidents(plans):
    states = ['CLOSED'] * 20 + ['RCA_COMPLETE'] * 9 + ['INVESTIGATING'] * 8 + ['OPEN'] * 3
    win = dict(CLOSED=(None, NOW - dt.timedelta(days=45)), RCA_COMPLETE=(NOW - dt.timedelta(days=30), NOW - dt.timedelta(days=8)),
               INVESTIGATING=(NOW - dt.timedelta(days=10), NOW - dt.timedelta(days=1)), OPEN=(NOW - dt.timedelta(days=4), NOW))
    mers = ['MER-0001', 'MER-0002', 'MER-0001', 'MER-0003', 'MER-0002', 'MER-0004', 'MER-0001', 'MER-0005', 'MER-0003', 'MER-0006', 'MER-0002', 'MER-0007', 'MER-0001', 'MER-0008']
    linked = set(); seeds = set(); incs = []
    extras_cycle = [0, 0, 1, 0, 2, 1, 0, 1, 2, 1, 0, 2]
    order_list = list(states); rng.shuffle(order_list)
    for i, st in enumerate(order_list):
        lo, hi = win[st]; inwin = lambda p: (lo is None or p['t0'] >= lo) and p['t0'] <= hi
        system = (i % 8 == 7)
        tcat = ['COMMUNICATION', 'COMPLAINT'][(i // 8) % 2] if system else ['DELAYED_ORDER', 'FAILED_DELIVERY', 'MERCHANT_ISSUE', 'DELAYED_ORDER', 'FAILED_DELIVERY', 'MERCHANT_ISSUE', 'DRIVER_ISSUE'][i % 7]
        if system: cand = [p for p in plans if p['cat'] in ('COMMUNICATION', 'COMPLAINT') and inwin(p) and p['n'] not in seeds]
        else:
            tm = mers[i % len(mers)]
            base = [p for p in plans if p['order'] and inwin(p) and p['n'] not in seeds]
            cand = ([p for p in base if p['cat'] == tcat and p['order']['mer'] == tm] or [p for p in base if p['cat'] == tcat]
                    or [p for p in base if p['order']['mer'] == tm] or base)
        cand = [p for p in cand if p['cat'] == tcat] or cand
        if st in ('INVESTIGATING', 'OPEN'):
            pref = [p for p in cand if p['status'] in ('IN_PROGRESS', 'OPEN', 'NEW', 'PENDING_CUSTOMER')]; cand = pref or cand
        seed = rng.choice(cand); seeds.add(seed['n']); linked.add(seed['n'])
        mer = seed['order']['mer'] if seed['order'] else None
        near = [p for p in plans if p['n'] not in linked and abs((p['t0'] - seed['t0']).days) <= 4 and ((mer and p['order'] and p['order']['mer'] == mer) or (not mer and p['cat'] in ('COMMUNICATION', 'COMPLAINT')))]
        k = min(extras_cycle[i % len(extras_cycle)], len(near)); ex = rng.sample(near, k)
        for p in ex: linked.add(p['n'])
        cat = IC[seed['cat']]; sev = rng.choice(dict(CRITICAL=['CRITICAL', 'HIGH'], HIGH=['HIGH', 'MEDIUM'], MEDIUM=['MEDIUM', 'LOW', 'MEDIUM'], LOW=['LOW', 'MEDIUM'])[seed['prio']])
        O = wall(seed['t0'], -rng.uniform(120, 1800)); Rp = min(wall(O, rng.uniform(10, 240)), NOW - dt.timedelta(minutes=30))
        inc = dict(state=st, cat=cat, sev=sev, mer=mer, seed=seed, cases=[seed] + ex, O=O, Rp=Rp, rc=rng.choice(RCMAP[cat]) if st in ('CLOSED', 'RCA_COMPLETE') else None,
                   dlv=seed['order'] if (seed['order'] and cat in ('DELAYED_DELIVERY', 'FAILED_DELIVERY')) else None)
        incs.append(inc)
    byk = collections.defaultdict(list)
    for x in incs:
        if x['rc'] and x['mer']: byk[x['mer']].append(x)
    for m, xs in byk.items():
        if len(xs) >= 2: xs[1]['rc'] = xs[0]['rc']
    incs.sort(key=lambda x: x['O'])
    pats = [('COMPLETED', 'IN_PROGRESS', 'OPEN'), ('IN_PROGRESS', 'OPEN', 'OPEN'), ('COMPLETED', 'COMPLETED', 'IN_PROGRESS'), ('OPEN', 'OPEN', 'IN_PROGRESS'), ('COMPLETED', 'OPEN', 'OPEN')]
    owners = AGENTS + LEADS + [MGR]; rcai = 0; closed_i = 0
    for n, x in enumerate(incs, 1):
        x['n'] = n; x['title'] = 'DEMO-INC-%03d %s' % (n, TITLES[x['cat']]); st = x['state']
        x['lead'] = rng.choice(LEADS + [MGR]); x['actions'] = []; x['factors'] = []; x['inv'] = None
        if st != 'OPEN':
            S_ = wall(x['Rp'], rng.uniform(60, 600)); x['inv'] = dict(start=S_, done=None)
            if st != 'INVESTIGATING': x['inv']['done'] = wall(S_, rng.uniform(1, 4) * 1440)
        if st in ('CLOSED', 'RCA_COMPLETE'): x['factors'] = rng.sample(FACT, rng.randint(1, 3))
        if st == 'INVESTIGATING': x['factors'] = rng.sample(FACT, rng.randint(0, 1))
        Cc = x['inv']['done'] if x['inv'] else None
        if st == 'CLOSED':
            types = ['CORRECTIVE', 'PREVENTIVE'] + (['PREVENTIVE'] if closed_i < 4 else []); closed_i += 1
            for t in types:
                due = (Cc + dt.timedelta(days=rng.randint(7, 28))).date(); cm = wall(Cc, rng.uniform(1, 30) * 1440)
                x['actions'].append(dict(type=t, status='COMPLETED', due=due, done=cm, owner=rng.choice(owners), txt=rng.choice(ACTTXT[t])))
            x['close'] = wall(max(a['done'] for a in x['actions']), rng.uniform(1, 3) * 1440)
        elif st == 'RCA_COMPLETE':
            pt = pats[rcai % len(pats)]; rcai += 1
            for t, stt in zip(['CORRECTIVE', 'PREVENTIVE', 'CORRECTIVE'], pt):
                due = (Cc + dt.timedelta(days=rng.randint(5, 30))).date()
                done = wall(Cc, rng.uniform(1, max(2, min(20, (NOW - Cc).days - 1))) * 1440) if stt == 'COMPLETED' else None
                x['actions'].append(dict(type=t, status=stt, due=due, done=done, owner=rng.choice(owners), txt=rng.choice(ACTTXT[t])))
        elif st == 'INVESTIGATING':
            due = (x['inv']['start'] + dt.timedelta(days=rng.randint(3, 14))).date()
            x['actions'].append(dict(type='CORRECTIVE', status='OPEN', due=due, done=None, owner=rng.choice(owners), txt='Contain the issue while the investigation completes'))
        for a in x['actions']:
            if a['done'] and a['done'] > NOW: raise RuntimeError('action completes in future')
        if st == 'CLOSED' and x['close'] > NOW: raise RuntimeError('close in future')
    return incs
