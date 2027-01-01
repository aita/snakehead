# SPDX-License-Identifier: MIT
# snakehead: dynamic
# What an object has of its own by a descriptor's name is a field where nothing asks for the order of an object's attributes
# (Syntax.Descriptors.shown; dynamic_descriptor_forms.py asks)
import copy, pickle
class Get:
    def __get__(self, o, c=None): return "got"
class Lazy:
    n = 0
    def __init__(self, f): self.f = f
    def __set_name__(self, c, n): self.name = n
    def __get__(self, o, c=None):
        Lazy.n += 1
        v = o.__dict__[self.name] = self.f(o)
        return v
class A:
    x = Get()
    def __init__(self, n): self.n = n
    @Lazy
    def big(self): return [self.n]
class B(A):
    y = Get()
    x = Get()
    @Lazy
    def big(self): return (self.n,)
for c in (A, B):
    a = c(1); b = c(2); b.x = [5]
    pass
    c = copy.copy(b); d = copy.deepcopy(b); print(c.x, d.x, c.x is b.x, d.x is b.x, copy.copy(a).x)
    print(a.big, a.big is a.big, b.big, Lazy.n, "big" in a.__dict__, a.__dict__["big"], b.__dict__.get("x"), a.__dict__.get("x", "none"))
    b.big = 3; print(b.big, hasattr(b, "big"), getattr(b, "x"), Lazy.n)
    setattr(b, "x", 1); b.x += 1; print(b.x)
    late = c.x; print(late)
    print(hasattr(a, "_snk_cached_x"))
def total(xs):
    t = 0
    for x in xs: t += x.big[0]
    return t
print(total([A(i) for i in range(9)] * 40 + [B(3)]), Lazy.n)
p, q = pickle.loads(pickle.dumps(b)), pickle.loads(pickle.dumps(A(6)))
print(p.x, p.n, p.big, q.x, q.n, q.big)
