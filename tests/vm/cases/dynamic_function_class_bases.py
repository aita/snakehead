# snakehead: mode=python
"""Bases, hooks, __new__, classes in classes and iterators of classes in functions."""
class Base:
    subs = []
    def __init_subclass__(cls, tag=None, **kw):
        super().__init_subclass__(**kw)
        Base.subs.append((cls.__name__, tag, getattr(cls, "val", None)))
def f(n):
    class A(Base, tag=n):
        val = [n]
        def get(self): return n, self.val
    class B(A):
        val = A.val + [2]
        def get(self): return super().get()
    return B().get(), A().get()
print(f(3), Base.subs)
def g(n):
    class A:
        def a(self): return n
    class B:
        xs = [n]
        def b(self): return 1
    class C(A, B):
        def c(self): return self.b(), self.xs, super().a()
    return C().c(), C.__mro__ if False else C.xs
print(g(4))
def h(n):
    if n:
        class A:
            def a(self): return n
        class B(A):
            def b(self): return self.a() + 1
        return B().b(), isinstance(B(), A)
print(h(4))
def new(n):
    class A:
        def __new__(cls, *a):
            o = super().__new__(cls)
            o.n = n
            return o
        def __init__(self, k): self.k = k
    a = A(3)
    return a.n, a.k
print(new(9))
def nested(n):
    class A:
        class B:
            xs = [n]
            def get(self): return n, A.B.xs
        b = B()
    return A.b.get(), A.B.__qualname__
print(nested(6))
def gen(n):
    class It:
        def __init__(self): self.i = 0
        def __iter__(self): return self
        def __next__(self):
            if self.i >= n: raise StopIteration
            self.i += 1
            return self.i
    yield from It()
print(list(gen(3)))
def exc(n):
    class MyErr(ValueError):
        def __str__(self): return f"err {n}"
    try: raise MyErr()
    except MyErr as e: return str(e), type(e).__name__
print(exc(2))


import functools, dataclasses
def f_b2(n):
    class C:
        table = {}
        for k in "ab":
            table[k] = n
        def m(self): return self.table
    return C.table
print(f_b2(2))


from dataclasses import dataclass
def f_b6(n):
    @dataclass
    class C:
        x: int = n
    return C()
print(f_b6(1))


import copy, pickle
def f_b8(n):
    class A:
        xs = [n]
        def __init__(self): self.v = n
        def __repr__(self): return f"A({self.v}, {self.xs})"
    a = copy.copy(A())
    b = copy.deepcopy(A())
    try: pickle.dumps(a)
    except Exception as e: print(type(e).__name__)
    return a, b, vars(a), A.__dict__["xs"] if False else 0, type(a) is A
print(f_b8(1))


def f_b9(n):
    class A:
        def __secret(self): return n
        def m(self): return self.__secret()
        __p = 5
        def q(self): return self.__p
    return A().m(), A().q()
print(f_b9(3))
def g_b9(n):
    class A:
        __p = [n]
        def q(self): return self.__p
    return A().q()
print(g_b9(3))
