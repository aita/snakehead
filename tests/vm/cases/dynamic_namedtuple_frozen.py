# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A named tuple's fields cannot be set, whether its type is known or not; % takes it as the tuple it is"""
from typing import NamedTuple
from collections import namedtuple
class P(NamedTuple):
    a: int
    b: int = 2
    def bump(self):
        self.a += 1
        return self
    def put(self):
        self.a = 9
Q = namedtuple("Q", "x y")
def t(f):
    try: print(f())
    except Exception as e: print(type(e).__name__, e)
p = P(1, 2)
q = Q(1, 2)
def s1():
    p = P(1, 2)
    p.a = 3
    return p
def s2():
    q.x = 3
def s3(v):
    v.a = 3
t(s1); t(s2); t(lambda: s3(p)); t(p.bump); t(p.put); t(lambda: setattr(q, "x", 3))
t(lambda: "%s-%s" % p)
t(lambda: "%s-%s" % q)
t(lambda: "%s" % (q,))
print(p, q)
d = {p: 1}
def s4():
    for k in d: k.a = 5
t(s4)
print(d)
