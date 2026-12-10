"""Static self-check of the generated demo plan (no database needed). Replays every case/delivery/incident against the documented rules."""
import io, contextlib, collections, re, os
with contextlib.redirect_stdout(io.StringIO()):
    import demo_emit as m
from demo_plan import TRANS, SID, NOW, AGENTS, LEADS, MGR, DRIVERS
bad = []
def chk(c, msg):
    if not c: bad.append(msg)
TERM = {'CLOSED', 'CANCELLED'}; RESOLVED = {'RESOLVED', 'CLOSED'}
# ---- cases
subj = set(); extref = set()
for p in m.plans:
    chk(p['subject'] not in subj, 'dup subject ' + p['subject']); subj.add(p['subject'])
    st = 'NEW'; prev = p['t0']; cur_emp = None; hist = 0
    for t, rank, kind, d in p['events']:
        chk(t >= prev, f"{p['subject']} chronology {kind}"); prev = t; chk(t <= NOW and t >= p['t0'], f"{p['subject']} time bounds {kind}")
        if kind == 'trans':
            chk((SID[st], SID[d['to']]) in TRANS, f"{p['subject']} illegal transition {st}->{d['to']}"); st = d['to']; hist += 1
        elif kind == 'assign':
            chk(st not in RESOLVED | {'CANCELLED'}, f"{p['subject']} assign while {st}"); chk(d['emp'] in AGENTS + LEADS + [MGR], 'assign eligibility')
            chk(d['emp'] != cur_emp, f"{p['subject']} assign to same employee"); cur_emp = d['emp']
        elif kind == 'escalate':
            chk(d['to'] in LEADS + [MGR], 'escalation target'); chk(st not in RESOLVED | {'CANCELLED'}, 'escalate while ' + st); cur_emp = d['to']
        elif kind == 'comm':
            chk(st not in TERM, f"{p['subject']} comm on terminal case"); ref = (p['n'], d['ref']); chk(ref not in extref, 'dup extref'); extref.add(ref)
            chk(len(d['body']) >= 10 or d['ch'] == 'PHONE', 'body too short')
        elif kind == 'preq': chk(d['start'] >= p['t0'] and d['start'] <= t, 'pause start/request order')
    chk(st == p['status'], f"{p['subject']} ends in {st}, planned {p['status']}")
    for d in p['pauses']:
        chk(d['req'] >= d['start'] and d['dec'] >= d['req'], 'pause times')
        if d['resume']: chk(d['resume'] >= d['dec'], 'resume before decision')
    chk(p['status'] != 'PENDING_CUSTOMER' or any(k['kind'] in ('open', 'pending', 'rejected') for k in p['pauses']), 'PC without pause record')
# ---- deliveries
VALID = {('PENDING', 'ASSIGNED'), ('ASSIGNED', 'OUT_FOR_DELIVERY'), ('OUT_FOR_DELIVERY', 'DELIVERED'), ('OUT_FOR_DELIVERY', 'FAILED'), ('FAILED', 'OUT_FOR_DELIVERY'), ('FAILED', 'RETURNED')}
onum = set()
for o in m.orders:
    chk(o['num'] not in onum, 'dup order'); onum.add(o['num']); chk(o['P'] >= o['O'], 'promise before order')
    s = 'PENDING'; prev = None
    for typ, t, notes in o['ev']:
        chk((s, typ) in VALID, f"{o['num']} illegal delivery transition {s}->{typ}"); s = typ
        chk(prev is None or t >= prev, f"{o['num']} event chronology"); prev = t; chk(t <= NOW, 'delivery event in future'); chk(t >= o['O'], 'event before order')
        chk(typ != 'FAILED' or notes, 'failure without reason')
    chk(all(d in DRIVERS for d in o['drivers']), 'driver role')
    ts = [t for t, _ in o['asg']]; chk(ts == sorted(ts), 'assignment order')
# ---- incidents
for x in m.incs:
    chk(x['Rp'] >= x['O'] and x['Rp'] <= NOW, 'incident reported<occurred'); chk(len(x['cases']) == len({c['n'] for c in x['cases']}), 'dup case in incident')
    if x['inv']:
        chk(x['inv']['start'] >= x['Rp'], 'investigation before report')
        if x['inv']['done']: chk(x['inv']['done'] >= x['inv']['start'] and x['inv']['done'] <= NOW, 'investigation completion')
    chk(x['rc'] is None or (x['inv'] and x['inv']['done']), 'root cause without completed investigation')
    if x['state'] == 'CLOSED':
        chk(all(a['status'] == 'COMPLETED' for a in x['actions']) and any(a['type'] == 'CORRECTIVE' for a in x['actions']), 'closed incident action rules')
        chk(x['close'] >= max(a['done'] for a in x['actions']), 'close before last action')
    for a in x['actions']:
        chk(a['done'] is None or (a['done'] >= x['inv']['done'] and a['done'] <= NOW), 'action completion bounds')
nsql = open('../database/seed_data/900_demo_operational_data.sql', encoding='utf-8').read()
code = '\n'.join(l for l in nsql.splitlines() if not l.strip().startswith('--'))
code = re.sub(r'\s--[^\n]*', '', code)
execs = len(re.findall(r'^EXEC ', nsql, flags=re.M)); print('EXEC statements in seed:', execs)
chk('DISABLE' not in code.upper() and 'NOCHECK' not in code.upper(), 'script must not disable constraints')
chk('IDENTITY_INSERT' not in code.upper(), 'script must not write identity columns')
chk(len(re.findall(r'\bRAND\(|NEWID\(|SYSUTCDATETIME\(|GETDATE\(|GETUTCDATE\(', code)) == 0, 'non-deterministic function in seed')
print('self-check problems:', len(bad)); [print(' -', b) for b in bad[:25]]
