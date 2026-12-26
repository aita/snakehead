# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class S:
    __slots__ = ("a", "b")
    def __init__(self):
        self.a = 1
class Pr:
    def __init__(self):
        self._v = 1
    @property
    def v(self):
        return self._v
    @v.setter
    def v(self, x):
        self._v = x
    @property
    def ro(self):
        return self._v * 2
class Late:
    def __init__(self, k):
        if k:
            self.x = k
def tryit(f):
    try:
        return f()
    except (AttributeError, TypeError) as e:
        return type(e).__name__ + ": " + str(e)
s = S()
p = Pr()
p.v = "ab"
print(tryit(lambda: s.b), tryit(lambda: s.a), p.v, p.ro, tryit(lambda: Late(0).x), Late(2).x, tryit(lambda: Late(1).y))
def setc():
    s.c = 1
def setro():
    p.ro = 5
print(tryit(setc), tryit(setro), tryit(lambda: Late(1).x()), hasattr(Late(0), "x"), hasattr(s, "b"))
p.v = 2.5
print(p.ro, p.v + 1)
