# SPDX-License-Identifier: MIT
# snakehead: mode=python
# str(), repr() and ascii() of objects whose __str__ or __repr__ gives an object of a class below str
import traceback
class X(str):
    pass
class Own(str):
    def __str__(self): return X("own:" + self[:])
    def __repr__(self): return "R"
class A:
    def __repr__(self): return X("a")
    __str__ = __repr__
class B(A):
    def __str__(self): return "b"
class C(B):
    def __repr__(self): return super().__repr__() + "!"
class D:
    def __str__(self): return 5
    def __repr__(self): return self
class E(Exception):
    def __str__(self): return X("exc")
class F(E):
    def __repr__(self): return X("F!")
class G(int):
    def __repr__(self): return X("g")
class H:
    pass
def show(f, x):
    try:
        r = f(x)
        print(type(r).__name__, r, end="; ")
    except TypeError as e: print(e, end="; ")
for x in [Own("z"), X("x"), A(), B(), C(), D(), E("e"), F("f"), G(3), 1.5, None, "s", [A()], ValueError("v")]:
    show(lambda v: str(v), x); show(lambda v: repr(v), x); show(lambda v: ascii(v), x); print()
print(A(), B(), C(), E("q"), G(2), [A(), G(1)], f"{A()} {A()!r}", "%s %r" % (A(), A()), {A(): 1})
def s1(x): return str(x)
print(s1(Own("k")) == "own:k", len(s1(A())), isinstance(s1(A()), X), {s1(A()): 2}["a"])
class Bad:
    def __str__(self): return X(1 / 0)
try: str(Bad())
except ZeroDivisionError: traceback.print_exc()
