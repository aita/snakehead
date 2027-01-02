# snakehead: mode=python
"""Classes in functions that run more than once: each object has the variables of the run that it was made in (compiler/ocaml/src/syntax/class_scopes.ml)."""
import copy
def deco(f):
    class Wrap:
        def __init__(self, k=1):
            self.k = k
            self.calls = 0
        def __call__(self, *a):
            self.calls += 1
            return f(*a) + self.k
    return Wrap(2)
a, b = deco(len), deco(lambda x: x * 2)
print(a("abc"), b(5), a("a"), a.calls, b.calls, vars(a), a.__dict__)
def counter(start):
    n = start
    class C:
        def up(self):
            nonlocal n
            n += 1
            return n
        def twin(self): return C()
        def same(self): return type(self)(), self.__class__().up()
    return C(), lambda: n
c, seen = counter(1); d, seen2 = counter(100)
print(c.up(), d.up(), c.twin().up(), seen(), seen2(), c.same()[1], seen())
e = copy.copy(c); g = copy.deepcopy(c)
print(e.up(), g.up(), seen())
class Base:
    def __init__(self, v=0): self.v = v
    def show(self): return type(self).__name__, self.v
def tree(n, tag):
    class Node(Base):
        def __init__(self, v, below=None):
            super().__init__(v)
            self.below = below
        def text(self): return f"{tag}{self.v}" + (self.below.text() if self.below else "")
    class Leaf(Node):
        def __init__(self): super().__init__(0)
        def text(self): return "leaf" + super().text()
    class Other(Leaf): pass
    class Plain(Base):
        def text(self): return tag
    top = Other()
    for i in range(n): top = Node(i, top)
    return top, Plain(5), Plain()
x, y, z = tree(2, "x"), tree(3, "y"), tree(1, "z")
print(x[0].text(), y[0].text(), z[0].text(), x[1].show(), y[1].text(), y[2].show(), isinstance(x[0], Base))
def it(xs):
    class It:
        def __iter__(self):
            for v in xs: yield v, len(xs)
        def __len__(self): return len(xs)
        def __eq__(self, o): return isinstance(o, It) and len(o) == len(xs)
        def __hash__(self): return len(xs)
    return It()
p, q, r = it([1, 2]), it("ab"), it("")
print(list(p), list(q), p == q, p == r, bool(r), len({p, q, r}))
def kw(a, *rest, b=2, **more):
    class K:
        def __init__(self, x, /, *args, y=3, **kwargs): self.t = (a, rest, b, more, x, args, y, kwargs)
    return K(1).t, K(1, 2, y=4, z=5).t
print(kw(1), kw(2, 3, b=4, c=5))
def inloop():
    out = []
    for i in range(3):
        class L:
            def get(self): return i
        out.append(L())
    return [o.get() for o in out]
print(inloop(), inloop())
def deep(n):
    class A:
        def make(self, k):
            class B:
                def get(self): return n, k, A().n()
            return B()
        def n(self): return n
    return A()
u, v = deep(1), deep(2)
print(u.make(3).get(), v.make(4).get(), u.make(5).get())
def ctx(log):
    class M:
        def __enter__(self): log.append("in"); return self
        def __exit__(self, *e): log.append("out")
    with M() as m: log.append(type(m) is M)
    return log
print(ctx([]), ctx([0]))
def runs(n):
    class R:
        def m(self): return n
    r = R()
    return r, lambda x: (isinstance(x, R), isinstance(x, (int, R)), type(x) is R, type(x) != R)
(r1, is1), (r2, is2) = runs(1), runs(2)
print(is1(r1), is1(r2), is2(r1), is2(r2), is1(3), r1.m(), r2.m())


class C:
    def __init__(self, k=1): self.k = k
    def a(self): return self.__class__()
    def b(self): return self.__class__(3).k


print(C().b(), C().a().k)
