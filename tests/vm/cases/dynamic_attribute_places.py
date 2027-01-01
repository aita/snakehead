# SPDX-License-Identifier: MIT
# snakehead: dynamic
# What a place that reads or stores an attribute keeps of the classes it saw (dyn_attr_fast, setattr_of): properties, and what the
# objects were given after __init__, in loops long enough to be compiled
class P:
    quiet = False
    def __init__(self, v): self._v = v; self.sets = 0
    @property
    def v(self):
        if self._v < 0: raise ValueError("negative")
        return self._v
    @v.setter
    def v(self, x):
        if x == 13 and not self.quiet: raise KeyError(x)
        self.sets += 1; self._v = x
class Q(P):
    @property
    def v(self): return self._v * 10
    @v.setter
    def v(self, x): self._v = -x
class Only:
    @property
    def v(self): return "only"
class Plain:
    def __init__(self, v): self.v = v
class Late: pass
class Over(Late): v = "class's"
class Asks:
    @property
    def v(self): raise AttributeError("inside")
    def __getattr__(self, n): return ("asked", n)
class Typed:
    def __init__(self): self._t = 0
    @property
    def t(self) -> int: return self._t
    @t.setter
    def t(self, x: int): self._t = x

def read(o): return o.v
def store(o, x): o.v = x
def attempt(f, *a):
    try: return f(*a)
    except Exception as e: return f"{type(e).__name__}: {e}"

late = Late(); late.v = "late"
many = Late(); many.a = many.b = many.c = many.d = many.e = many.f = many.g = 0; many.v = "many"
objects = [P(1), Q(2), Only(), Plain(3), late, many, Over(), Asks(), P(-1)]
seen = {}
for i in range(400):
    for o in objects:
        x = attempt(read, o)
        seen[str(x)] = seen.get(str(x), 0) + 1
print(seen)
for i in range(300):
    for o in objects:
        x = attempt(store, o, i % 14)
        if x is not None: seen[x] = seen.get(x, 0) + 1
print(seen, [(type(o).__name__, attempt(read, o)) for o in objects], objects[0].sets, objects[8].sets)

# the name stays what it was where a read raises
def keeps(os):
    x, n = "before", 0
    for o in os:
        try: x = o.v
        except ValueError: n += 1
    return x, n
print(keeps([P(4), P(-2), P(5), P(-3)] * 50))

# what is there, then is not, then is again, at one place
def has(o): return hasattr(o, "w"), getattr(o, "w", None)
o = Late(); counts = []
for i in range(60):
    if i % 3 == 0: o.w = i
    elif i % 3 == 1: del o.w
    counts.append(has(o))
print(counts[:7], counts[-3:], sorted(o.__dict__))

# names that are computed
def turn(os, names):
    t = 0
    for i in range(200):
        for o in os:
            for n in names:
                setattr(o, n, getattr(o, n, 0) + 1)
                t += getattr(o, n)
    return t
P.quiet = True
os = [Plain(0), P(0), Late(), Typed()]
print(turn(os, ["v", "t", "_v", "other"]), [sorted(vars(o).items()) for o in os])
t = Typed(); print(attempt(setattr, t, "t", 3), t.t, attempt(getattr, t, "none"), attempt(getattr, objects[8], "v"))
