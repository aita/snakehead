# snakehead: mode=python
"""Classes in functions whose class statement makes another class in each run: the variables they read (compiler/ocaml/src/syntax/class_scopes.ml)."""
def simple(n):
    class C:
        def get(self):
            return n
    return C().get()
print(simple(3))

def changed(n):
    seen = []
    class C:
        def add(self):
            nonlocal n
            n += 1
            seen.append(n)
            return n
    c = C()
    n = 10
    c.add()
    n += 5
    return c.add(), n, seen
print(changed(1))

def later():
    class A:
        def make(self):
            return B(x)
    class B:
        def __init__(self, v):
            self.v = v
        def back(self):
            return A
    x = 7
    return A().make().v, B(1).back() is A
print(later(), later.__name__)

def loops():
    out = []
    for i in range(3):
        class K:
            z = 4
            def f(self): return self.z
        out.append(K().f())
    return out
print(loops())

def block(flag):
    if flag:
        class C:
            def who(self): return "yes", C.__name__, type(self) is C
    else:
        class C:
            def who(self): return "no", C.__name__, type(self) is C
    return C().who(), C.__qualname__
print(block(True), block(False))

def body(n):
    class C:
        xs = []
        ys = [n, n + 1]
        total = sum(ys)
        a, b = 1, n
        for i in range(3):
            xs.append(i * b)
        if n > 2:
            big = True
        else:
            big = False
        def m(self):
            return self.xs, self.total, self.a, self.b, self.i, self.big
    C.xs.append(9)
    return C().m(), C.ys, C.total
print(body(5))

def deco(cls):
    cls.tag = "t"
    return cls
def wrap(n):
    def d(cls):
        return (cls, n)
    return d
def decorated():
    @wrap(2)
    class C:
        v = 1
        def me(self): return C[1]
    c, n = C
    return c.v, n, c().me(), c.__name__
print(decorated())

def stored():
    class C:
        n = 0
        def __init__(self):
            type(self).n += 1
    C(); C()
    C.n += 1
    return C.n
print(stored())
class Test:
    def run(self):
        out = []
        class Inner:
            def hit(self, v):
                out.append(v)
                return self
        i = Inner()
        return i.hit(4) is self, out
    def note(self, out, v):
        out.append(v)
pass
def names(C):
    try:
        class C:
            v = 1
    finally:
        pass
    D = C
    C = 5
    return D.v, C, D.__name__
print(names(1))
def two(n):
    def inner(k):
        class C:
            def get(self): return n + k
        return C()
    return inner(5).get()
print(two(1))

def gen(n):
    for i in range(n):
        yield i
    class C:
        def m(self): return n
    yield C().m()
print(list(gen(2)))
def outer():
    x = 1
    def inc():
        nonlocal x
        x += 1
    class C:
        def m(self):
            inc()
            return x
        def f(self):
            return [x + i for i in range(2)], (lambda: x)(), {k: x for k in "a"}
    c = C()
    r = c.m(), c.m(), c.f(), x
    return r
print(outer())
def shadow(x, y):
    class C:
        x = 5
        def a(self, x): return x
        def b(self): return x, self.x
        def c(self):
            y = 3
            return y
        def d(self): return [y for y in range(2)], y
    c = C()
    return c.a(1), c.b(), c.c(), c.d()
print(shadow("X", "Y"))
def handler():
    try:
        1 / 0
    except ZeroDivisionError as e:
        kept = e
        class C:
            def m(self): return type(kept).__name__
    return C().m()
print(handler())
def params(*args, **kw):
    class C:
        def m(self): return args, kw
    return C().m()
print(params(1, a=2))
def selfref():
    class Node:
        def __init__(self, v): self.v = v
        def next(self): return Node(self.v + 1)
        @classmethod
        def make(cls, v): return cls(v)
        @staticmethod
        def zero(): return Node(0)
    return Node.make(3).next().v, Node.zero().next().v
print(selfref(), selfref())
def inloop():
    out = []
    for i in range(2):
        class C:
            def __init__(self): self.k = 1
            def m(self): return self.k
        out.append(C)
    return out[0]().m(), out[1]().m()
print(inloop())
def loopvar():
    for i in range(3):
        if i == 2:
            class C:
                def m(self): return i
    return C().m()
print(loopvar())
class Outer:
    y = 7
    def run(self, z):
        me = self
        class In:
            def get(self): return me.y + z, me is self
        return In().get()
print(Outer().run(1))
def defaults(a):
    class C:
        def m(self, k=3, *, j="q"): return a, k, j
    return C().m(4), C().m(j=1)
print(defaults(0))
def eqs():
    class A:
        def __eq__(self, o): return NotImplemented
    class B(A):
        def __eq__(self, o): return True
    return A() == B(), B() != A(), B() == 1
print(eqs())
def inner_class_deep(n):
    class A:
        def make(self):
            class B:
                def get(self): return n
            return B().get()
    return A().make()
print(inner_class_deep(8))
