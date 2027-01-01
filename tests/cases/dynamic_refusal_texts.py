# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What CPython says of a value that an operation does not take, a class of datetime by its module's name too.
import datetime
from collections import ChainMap, OrderedDict, deque


def tried(f, *a):
    try:
        print(f(*a))
    except Exception as e:
        print(type(e).__name__, e)


def isin(x, s):
    return x in s


def dele(o, k):
    del o[k]


tried(isin, datetime.date(2020, 1, 1), "abc")
tried(isin, 1, "abc")
tried(isin, "b", "abc")
tried(isin, 1, b"abc")
tried(dele, datetime.date(2020, 1, 1), 1)
tried(dele, (1, 2), 0)
tried(dele, "ab", "x")
c = ChainMap({}, {"a": 1})
tried(c.pop, "a")
tried(c.pop, "a", 5)
c["k"] = c.maps[1]
tried(c.popitem)
o = OrderedDict(a=1)
o["o"] = o
print(o, list(o.keys()))
q = deque([1.0, "a"])
print(1.0 in q, q.count("a"), q)
