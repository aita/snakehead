# SPDX-License-Identifier: MIT
"""Typed code calls methods of dynamic classes by keyword and with defaults, where the program stores their names, for other classes or for theirs."""
import calendar

import dy
from snakehead import log

log.configure(sink=log.Json(dy.Out()))
log.info("x")
c = dy.Counter()
print(c.add(n=3), c.add())
f = c.add
print(f(4))
print(calendar.TextCalendar().formatmonth(2020, 2, w=3))
u = dy.Up()
print(u.twice(), u.twice(3, by=4), u.twice(n=2))
dy.patch2(u)
print(u.twice(), u.twice(3, by=4), u.twice(n=2))
