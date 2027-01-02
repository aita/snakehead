# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A __setattr__ below a base that knows nothing of it; an object that cannot change
class Base:
    kind = "base"
    def __init__(self, x):
        self.x = x
        self.items = []
        self.n = 0
    def bump(self):
        self.n += 1
        self.a, (self.b, *self.c) = 1, (2, 3, 4)
        return self.n
class Logged(Base):
    log = []
    def __setattr__(self, name, value):
        Logged.log.append((name, value))
        super().__setattr__(name, value)
b = Base(1); b.x = 5; b.bump(); print(vars(b))
d = Logged(2); d.x = 6; d.bump(); d.kind = "own"; print(vars(d), Logged.log)
class More(Logged):
    def __setattr__(self, name, value):
        if name.startswith("_"): object.__setattr__(self, name, value)
        else: Logged.__setattr__(self, name, value * 2 if isinstance(value, int) else value)
m = More(3); m._p = 1; m.q = 2; m.q += 1; print(vars(m))
for m.i in range(3): pass
print(m.i)
for o in (b, d, m):
    o.z = "z"
    setattr(o, "w", 1)
    print(o.z, o.w)
setattr(m, "vv", 21); print(m.vv, getattr(m, "vv"))
m.__setattr__("uu", 1); print(m.uu)
b.__setattr__("uu", 1); print(b.uu)
def make(): return d
make().zz = 9; print(d.zz, len(Logged.log))
make().zz += 9; print(d.zz)
x = m.r = b.r = 7; print(x, m.r, b.r)
Base.kind = "changed"; print(b.kind, d.kind, m.kind)
class Immutable:
    __slots__ = ("a", "b")
    def __init__(self, a, b):
        object.__setattr__(self, "a", a)
        object.__setattr__(self, "b", b)
    def __setattr__(self, *args): raise AttributeError(f"{type(self).__name__} is immutable")
    def __delattr__(self, *args): raise AttributeError("no")
i = Immutable(1, 2)
for f in (lambda: setattr(i, "a", 3), lambda: delattr(i, "a"), lambda: i.__setattr__("a", 1)):
    try: f()
    except AttributeError as e: print(e)
try: i.c = 1
except AttributeError as e: print(e)
try: del i.a
except AttributeError as e: print(e)
print(i.a, i.b)
