# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What a place that reads or stores an attribute keeps of a class whose property it is (dyn_attr_fast, setattr_of), in loops long
# enough to be compiled: getters and setters that raise, those of classes below, and other classes at the same place
class P:
    def __init__(self, v): self._v = v; self.sets = 0
    @property
    def v(self):
        if self._v < 0: raise ValueError("negative")
        return self._v
    @v.setter
    def v(self, x):
        if x == 13: raise KeyError(x)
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
class Deep:   # (a property that reads one at the same kind of place)
    def __init__(self, of): self.of = of
    @property
    def v(self): return read(self.of)
    @v.setter
    def v(self, x): store(self.of, x)

def read(o): return o.v
def store(o, x): o.v = x
def attempt(f, *a):
    try: return f(*a)
    except Exception as e: return f"{type(e).__name__}: {e}"

late = Late(); late.v = "late"
objects = [P(1), Q(2), Only(), Plain(3), late, Over(), Asks(), P(-1), Deep(Deep(P(7)))]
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
print(seen, [(type(o).__name__, attempt(read, o)) for o in objects], objects[0].sets, objects[7].sets)

# the name stays what it was where a read raises
def keeps(os):
    x, n = "before", 0
    for o in os:
        try: x = o.v
        except ValueError: n += 1
    return x, n
print(keeps([P(4), P(-2), P(5), P(-3)] * 50), keeps([P(-1)] * 99))

# one class, in one loop
def spin(o, n):
    t = 0
    for i in range(n):
        o.v = i
        t += o.v
        o.v += 1
    return t, o.v
P.__name__, print(spin(P(0), 12), spin(Deep(P(0)), 12), spin(Q(0), 5000), spin(Plain(0), 5000))
