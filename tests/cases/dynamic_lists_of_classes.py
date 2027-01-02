# SPDX-License-Identifier: MIT
# snakehead: mode=python
# lists of classes: what is read of one is the class, wherever the list was made
class A:
    def __init__(self, n): self.n = n
class B(A): pass
def show(x): print(x, [repr(y) for y in x] if isinstance(x, (list, tuple)) else x)
def make(k, v): return [c(v).n for c in k]
one = [A]; two = [A, B]
show(one); show(two); show([ValueError]); show([int]); show([int, str]); show([[A], [B]]); show([[A]]); show(([A], [B, A])); show([None, A])
print(one == [A], [A] in [[A], [B]], [[A]] == [[A]], one.index(A), A in one, B in one)
for k in ([A], [A, B], [B]): print(make(k, 2), k[0].__name__, k[-1] is A, len(k))
d = {"a": [A], "b": [A, B]}
for n, k in d.items(): print(n, make(k, 3), k)
def grow(l, c): l.append(c); return l
print(grow(one, B), one, grow([A], int))
def pick(excs):
    try: raise KeyError("x")
    except tuple(excs) as e: return type(e).__name__
print(pick([KeyError]), pick([ValueError, KeyError]))
def types(l): return [t("3") for t in l]
print(types([int]), types([int, float, str]))
def look(x, k): return x[k]
t1 = (A, B); t2 = [(A, 1), (B, 2)]; d1 = {"a": A, "b": B}; d2 = {1: A}; d3 = {"k": [A]}; d4 = {"k": (A, 1)}; d5 = {A: 1}
for x, k in ((t1, 0), (t2, 1), (d1, "a"), (d2, 1), (d3, "k"), (d4, "k"), (d5, A), ([None, A], 1)): print(look(x, k), x)
class H:
    def __init__(self, ks): self.ks = ks; self.one = [A]; self.m = {"a": A}
    def mk(self, i): return self.ks[i % len(self.ks)](i).n + self.one[0](1).n
for h in (H([A]), H([A, B])): print(h.mk(1), h.__dict__, getattr(h, "one"), look(h.m, "a"))
class RA:
    def __init__(self, n): self.n = n
    def go(self): return self.n
class RB:
    def __init__(self, n): self.n = n
    def go(self): return self.n + 1
class RD:
    def __init__(self, n): self.n = n
    def go(self): return self.n + 2
class RE(RD):
    @property
    def p(self): return self.n
    def go(self): return self.p + 3
def ring(kinds):
    first = kinds[0](0)
    t = first.go()
    for i in range(1, 5):
        t += kinds[i % len(kinds)](i).go()
    return t
for kinds in ([RA], [RA, RB], [RA, RD, RE]):
    print(ring(kinds))
