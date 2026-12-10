import collections
from demo_model import *
plans = make_cases()
# customers: assign each case a customer (orders reuse the case customer)
for p in plans: p['cust'] = rng.randint(1, 30)
orders = make_orders(plans)
for o in orders:
    if o['case'] is None: o['cust'] = rng.randint(1, 30)
    else: o['cust'] = o['case']['cust']
incs = make_incidents(plans)
st = collections.Counter(p['status'] for p in plans); print('status', dict(st))
print('FR ', dict(collections.Counter(p['sim']['fr'] for p in plans)))
print('RES', dict(collections.Counter(p['sim']['res'] for p in plans)))
print('breach rows', sum(p['sim']['breaches'] for p in plans), '| assigns', sum(p['assigns'] for p in plans),
      '| comms', sum(len(p['comms']) for p in plans), '| pauses', len([d for p in plans for d in p['pauses']]), dict(collections.Counter(d['kind'] for p in plans for d in p['pauses'])))
print('orders', len(orders), dict(collections.Counter(o['kind'] for o in orders)), '| delivery events', sum(len(o['ev']) for o in orders))
print('incidents', len(incs), dict(collections.Counter(i['state'] for i in incs)), '| links', sum(len(i['cases']) for i in incs),
      '| investigations', sum(1 for i in incs if i['inv']), '| actions', sum(len(i['actions']) for i in incs))
od = [a for i in incs for a in i['actions'] if a['status'] in ('OPEN', 'IN_PROGRESS') and a['due'] < NOW.date()]
print('overdue actions', len(od), '| statuses', dict(collections.Counter(a['status'] for i in incs for a in i['actions'])))
pairs = collections.Counter((i['mer'], i['rc']) for i in incs if i['rc'] and i['mer']); print('recurring pairs (>=2):', {k: v for k, v in pairs.items() if v >= 2})
print('rc codes', dict(collections.Counter(i['rc'] for i in incs if i['rc'])), '| cats', dict(collections.Counter(i['cat'] for i in incs)), '| sev', dict(collections.Counter(i['sev'] for i in incs)))
print('unassigned open cases', sum(1 for p in plans if p['status'] == 'NEW'), '| cases w/ orders', sum(1 for p in plans if p['order']))
