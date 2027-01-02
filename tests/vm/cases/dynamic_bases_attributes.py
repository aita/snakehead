# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What is set on a class that is one of several bases, by its name, by cls and by type(self)."""
class A:
    n = 0
    @classmethod
    def inc(cls):
        cls.n += 1
        return cls.n
    def bump(self):
        type(self).n += 1
        self.__class__.n += 1
class C: pass
class D(A, C): pass
print(A.inc(), A.inc(), A.n, D.n, D().n)
print(D.inc(), D.n, A.n)
A().bump()
print(A.n, D.n)
D().bump()
print(A.n, D.n)


class AC5:
    xs = [1]
    n = 1
    d = {}
    def put(self): self.xs.append(2); AC5.n += 1; self.d["k"] = AC5
AC5.n = 7
class CC5: pass
class DC5(AC5, CC5): pass
DC5().put(); AC5().put()
print(AC5.xs, DC5.xs, AC5.n, DC5.n, DC5.d is AC5.d)
AC5.xs += [3]
AC5.xs = AC5.xs + [4]
print(AC5.xs, DC5.xs, AC5.xs is DC5().xs)
def reset():
    AC5.n = AC5.xs = 0
reset()
print(DC5.n, DC5.xs)
class Ctr:
    count = 0
    def __init__(self):
        Ctr.count += 1
        self.id = self.__class__.count
class P(Ctr, CC5): pass
print(P().id, Ctr().id, P().id, Ctr.count, P.count)


class AC3:
    n = 1
class CC3: pass
class DC3(AC3, CC3): pass
AC3.new = 4
print(AC3.new, DC3.new, DC3().new)


class AW2:
    n = 0
    @classmethod
    def inc(cls):
        cls.n += 1
        return cls.n
class CW2: m = 1
AW2.n = 3
class DW2(AW2, CW2):
    def go(self): return AW2.inc()
print(AW2.n, DW2.n)
print(DW2().go(), AW2.n, DW2.n, DW2.inc(), AW2.inc(), AW2.n, DW2.n)
