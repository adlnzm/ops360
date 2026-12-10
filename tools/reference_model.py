"""Independent Python reference model of the SLA business-time rules.
Used ONLY to derive/cross-check expected values in the T-SQL tests.
Calendar: UTC+3, Sun-Thu 07:00-20:00 local (04:00-17:00 UTC). Seconds precision."""
from datetime import datetime, timedelta, time

OFF = timedelta(hours=3)
OPEN, CLOSE = time(7, 0), time(20, 0)
HOLIDAYS = set()

def working(d):
    return d.weekday() in (6, 0, 1, 2, 3) and d not in HOLIDAYS   # Sun..Thu

def bsec(frm, to):
    if to <= frm: return 0
    f, t = frm + OFF, to + OFF
    tot, d = 0, f.date()
    while d <= t.date():
        if working(d):
            o = datetime.combine(d, OPEN); c = datetime.combine(d, CLOSE)
            s, e = max(f, o), min(t, c)
            if e > s: tot += int((e - s).total_seconds())
        d += timedelta(days=1)
    return tot

def add(start, secs):
    cur = start + OFF; rem = secs; d = cur.date()
    for _ in range(4000):
        if working(d):
            o = datetime.combine(d, OPEN); c = datetime.combine(d, CLOSE)
            s = max(cur, o)
            if s < c:
                av = int((c - s).total_seconds())
                if rem <= av: return s + timedelta(seconds=rem) - OFF
                rem -= av
        d += timedelta(days=1); cur = datetime.combine(d, time(0, 0))

def union(iv):
    out = []
    for s, e in sorted(iv):
        if out and s <= out[-1][1]: out[-1] = (out[-1][0], max(out[-1][1], e))
        else: out.append((s, e))
    return out

def paused(iv): return sum(bsec(s, e) for s, e in union(iv))
D = lambda s: datetime.strptime(s, "%Y-%m-%d %H:%M:%S")
F = lambda x: x.strftime("%Y-%m-%d %H:%M:%S")

if __name__ == "__main__":
    st = D("2026-03-01 08:00:00")
    print("MED FR due        ", F(add(st, 60*60)))
    print("MED RES due       ", F(add(st, 780*60)))
    print("HIGH RES due      ", F(add(st, 480*60)))
    print("HIGH FR due       ", F(add(st, 30*60)))
    p = paused([(D("2026-03-01 10:00:00"), D("2026-03-01 11:30:00"))])
    print("open pause 10:00-11:30 secs", p, "due", F(add(st, 780*60+p)))
    p = paused([(D("2026-03-01 10:00:00"), D("2026-03-01 12:00:00"))])
    print("resumed 10-12 secs", p, "due", F(add(st, 780*60+p)))
    p = paused([(D("2026-03-01 10:00:00"), D("2026-03-01 12:00:00")), (D("2026-03-01 11:00:00"), D("2026-03-01 13:00:00"))])
    print("overlap secs", p, "due", F(add(st, 780*60+p)))
    st2 = D("2026-03-05 08:00:00")
    p = paused([(D("2026-03-05 16:00:00"), D("2026-03-08 06:00:00"))])
    print("Thu case res due  ", F(add(st2, 780*60)), "| pause across weekend secs", p, "due", F(add(st2, 780*60+p)))
    p = paused([(D("2026-03-01 10:00:00"), D("2026-03-01 11:00:00"))])
    print("resolved-while-paused secs", p, "due", F(add(st, 780*60+p)))
    st3 = D("2026-03-06 10:00:00")
    print("Fri-created FR due", F(add(st3, 3600)), "RES due", F(add(st3, 780*60)))
