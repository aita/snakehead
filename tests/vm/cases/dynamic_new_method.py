# SPDX-License-Identifier: MIT
# snakehead: mode=python
class Single:
    _it = None
    def __new__(cls, *args, **kwargs):
        if cls._it is None:
            cls._it = super().__new__(cls)
        return cls._it
    def __init__(self, x=1):
        self.x = x
a = Single(3); b = Single()
print(a is b, a.x, type(a).__name__, isinstance(a, Single))
class A:
    def __new__(cls, x):
        o = object.__new__(cls)
        o.made = x
        return o
print(A(3).made)
class B(A):
    def __init__(self, x):
        super().__init__()
        self.y = x * 2
class C(B):
    def __new__(klass, x, *more):
        print("new", klass.__name__, more)
        return super().__new__(klass, x + 1)
    def __init__(self, x, *more):
        B.__init__(self, x)
        self.more = more
b = B(2); c = C(5, 6, 7)
print(b.made, b.y, c.made, c.y, c.more, type(c).__name__, vars(c) == {"made": 6, "y": 10, "more": (6, 7)})
class Other:
    def __new__(cls): return 42
print(Other())
def mk(k, *a): return k(*a)
print(mk(C, 1).y, mk(Other), mk(A, x := 9).made, mk(B, 4).made)
class Reg:
    all = {}
    def __new__(cls, name):
        if name in cls.all: return cls.all[name]
        s = object.__new__(cls)
        cls.all[name] = s
        return s
    def __init__(self, name): self.name = name
    def __repr__(self): return f"Reg({self.name!r})"
    @classmethod
    def of(cls, n): return cls(n)
print(Reg("a") is Reg("a"), Reg.of("b"), Reg.all, [Reg(n) for n in "ab"])
try: A()
except TypeError as e: print(type(e).__name__)
