# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Class attributes given after the class: C.ZERO = C(0), a class below with its own, in a loop that has read them."""
class V:
    def __init__(self, x): self.x = x
    def __eq__(self, o): return isinstance(o, V) and self.x == o.x
    def __hash__(self): return hash(self.x)
    def up(self): return V.UP.x + self.x
V.ZERO = V(0)
V.UP = V(1)
print(V.ZERO.x, V(5).up(), V(0) == V.ZERO, V(3).UP.x)
class W(V): pass
print(W.ZERO is V.ZERO, W(1).UP is V.UP, W.UP.x)
W.UP = V(10)
print(W.UP.x, V.UP.x, W(1).UP.x, V(1).UP.x, W(1).up())
def total(o, n):
    t = 0
    for i in range(n):
        if i == n // 2: W.UP = V(100)
        t += o.UP.x
    return t
print(total(W(0), 3000), total(V(0), 3000))
w = W(1)
w.UP = V(7)
print(w.UP.x, W.UP.x, vars(w).keys())
for f in (lambda: V.NOPE, lambda: V(1).NOPE, lambda: W.LATE):
    try: print(f())
    except AttributeError as e: print(e)
def late(): W.LATE = 3
try: print(V.LATE)
except AttributeError as e: print(e)
late(); print(W.LATE, W(0).LATE, hasattr(V, "LATE"), hasattr(W, "LATE"), hasattr(V(0), "LATE"), getattr(V, "LATE", None))
V.LATE = 4; print(V.LATE, W.LATE)
W.LATE += 1; V.LATE += 10; print(V.LATE, W.LATE)
