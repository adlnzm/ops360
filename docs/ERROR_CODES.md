# Error codes (THROW numbers)
50000 as-of in the future · 50001 CaseSLA not found (recalc) · 50002 calendar has no working time
**501xx assign SLA**: 101 case not found · 102 terminal/resolved · 103 already assigned · 104 no policy · 105 ambiguous policy · 106 case created after as-of
**502xx policy change**: 201 CaseSLA · 202 completed/NA · 203 same policy · 204 policy not found · 205 inactive · 206 not effective at that time (future/expired) · 207 different calendar · 208 before SLA start · 209 future effective time · 210 not after current history row · 211 reason required · 212 employee
**503xx pauses**: 301 CaseSLA · 302 reason · 303 scope · 304 before SLA start · 305 future start · 306 clock not pending · 307 duplicate · 308 employee · 311 pause not found · 312 not pending · 313 clock no longer pending · 314 employee · 315 rejection reason · 321 not found · 322 not approved · 323 already resumed · 324 before start · 325 future · 326 employee
**504xx comms**: 401 not found · 411 case not found · 412 case closed/cancelled · 413 future timestamp · 414 unknown channel/type · 415 before case creation
**505xx cases**: 501 customer · 502 category · 503 priority · 504 subject · 505 future creation · 506 order/customer mismatch · 511 transition not allowed · 512 resolution summary · 513 cancellation reason · 514 not found · 515 before creation · 516 future
**506xx assignments**: 601 case not found · 602 resolved/closed/cancelled · 603 employee not eligible · 604 same assignee · 605 time precedes previous · 611 escalation target · 612 reason
**507xx incidents**: 701–785 (see procedure headers) · **508xx deliveries**: 801–825 (see procedure headers)
SQL Server's own 2601/2627 appear when a unique index/constraint blocks a duplicate.
