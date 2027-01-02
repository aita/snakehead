# snakehead: mode=python
# __getattr__: asked for what an object does not have, by reads, calls, getattr() and hasattr().
class Proxy:
    def __init__(self, target): self._t = target
    def __getattr__(self, name): return getattr(self._t, name)
class Real:
    def __init__(self): self.x = 3
    def hi(self, n=1): return "hi" * n
p = Proxy(Real())
print(p.x, p.hi(), p.hi(2), p.hi(n=3))
try: p.nope
except AttributeError as e: print(e)
print(hasattr(p, "x"), hasattr(p, "zz"), getattr(p, "zz", 5), getattr(p, "x"))


class Rec:
    def __init__(self, **k): self.__dict__.update(k)
    def __getattr__(self, name):
        if name.startswith("_"): raise AttributeError(name)
        return name.upper()
r = Rec(a=1)
print(r.a, r.b, hasattr(r, "_q"))


class Cfg:
    def __init__(self, data): self.data = data
    def __getattr__(self, name):
        try: return self.data[name]
        except KeyError: raise AttributeError(f"no setting {name}") from None
    def total(self): return self.width * self.height
c = Cfg({"width": 3, "height": 4})
print(c.width, c.total())
class SubCfg(Cfg):
    depth = 9
    def vol(self): return self.total() * self.depth
s = SubCfg({"width": 1, "height": 2}); print(s.vol(), s.depth, s.width)
for o in (c, s):
    try: print(o.color)
    except AttributeError as e: print("E", e)


class Rpc:
    def __getattr__(self, name):
        def call(*args, **kw): return (name, args, sorted(kw.items()))
        return call
r = Rpc(); print(r.add(1, 2, z=3), r.sub()); f = r.mul; print(f(4))


class LazyValue:
    def __init__(self): self.n = 0
    def __getattr__(self, name):
        if name == "value":
            self.n += 1
            self.value = 42
            return self.value
        raise AttributeError(f"{type(self).__name__!r} object has no attribute {name!r}")
z = LazyValue(); print(z.value, z.value, z.n)
try: z.other
except AttributeError as e: print(e)


class Base:
    def __init__(self): self.a = 1
    @property
    def bad(self): return self.missing_thing
    @property
    def ok(self): return 5
class G(Base):
    def __getattr__(self, name):
        if name in ("missing_thing",): raise AttributeError("inner " + name)
        return "got " + name
g = G()
print(g.a, g.ok, g.bad, g.other, g.a)
g.other = 3; print(g.other);
print(callable(getattr(g, "zz")), vars(g))
try: print(g.zz())
except TypeError as e: print(e)


class Chain:
    def __init__(self, path=""): self.path = path
    def __getattr__(self, name): return Chain(f"{self.path}.{name}" if self.path else name)
    def __call__(self, *a): return (self.path, a)
    def __str__(self): return self.path
api = Chain()
print(api.users.list(1), api.a.b.c, str(api.x))


import copy
class W:
    def __init__(self, inner): self.inner = inner
    def __getattr__(self, n):
        if n.startswith("__"): raise AttributeError(n)
        return getattr(self.inner, n)
    def __len__(self): return 7
w = W([3, 1, 2])
w.sort(); w.append(9); print(w.inner, len(w), w.index(9), w.count(3))
w2 = W("abc"); print(w2.upper(), w2.replace("a", "z"), [m for m in ("upper", "nope") if hasattr(w2, m)])
fs = [w2.upper, w.pop]; print([f() for f in fs])


class E:
    def __getattr__(self, name): raise KeyError(name)
try: E().x
except KeyError as e: print("KeyError", e)
try: print(hasattr(E(), "x"))
except KeyError as e: print("KeyError", e)
try: print(getattr(E(), "x", 1))
except KeyError as e: print("KeyError", e)
class Endless:
    def __getattr__(self, name): return self.other
try: Endless().x
except RecursionError: print("RecursionError")


from dataclasses import dataclass
@dataclass
class P:
    x: int = 1
    def __getattr__(self, name): return name * self.x
p = P(2); print(p.ab, p.x, p, p == P(2))
def attrs(o, names): return [getattr(o, n) for n in names]
print(attrs(p, ["x", "y"]))


class Lazy:
    def __init__(self, on):
        self.on = on
        if on: self.early = 1
    def __getattr__(self, name):
        if name == "early": return "asked"
        if name == "table":
            self.table = {"k": 1}
            return self.table
        raise AttributeError(name)
    def use(self): return self.early, self.table, self.table is self.table
    def fill(self): self.late = 3
    def peek(self): return self.late
a = Lazy(True); b = Lazy(False)
print(a.use(), b.use(), a.early, b.early)
try: a.peek()
except AttributeError as e: print("no", e)
a.fill(); print(a.peek(), a.late, hasattr(b, "late"))
class Sub(Lazy):
    @property
    def size(self): return len(self.table) + self.gone
s = Sub(False)
try: s.size
except AttributeError as e: print("no", e)
