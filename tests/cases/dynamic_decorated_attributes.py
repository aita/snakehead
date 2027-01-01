# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The names of decorated functions and methods, and of the functions made in them.
import functools
def reg(f):
    return f
def note(**kw):
    def d(f):
        f.kw = kw
        return f
    return d
@reg
def top():
    def in1(): pass
    return in1, lambda: 0, lambda *a: a
print([g.__qualname__ for g in top()], [g.__name__ for g in top()], top.__qualname__)
def f():
    @reg
    @note(a=1)
    def two(x):
        def deep(): pass
        return deep
    two.y = 1
    return two
print(f().__name__, f().kw, f()(1).__qualname__)
class K:
    @reg
    def m(self, x):
        def loc(): pass
        return loc
    @note(b=2)
    def n(self): return lambda *a: 1
    @staticmethod
    def s():
        def q(): pass
        return q
    @functools.wraps(reg)
    def w(self): pass
print(K.m.__qualname__, K().m(1).__qualname__, K.n.kw, K().n().__qualname__, K.s().__qualname__, K.w.__qualname__, K.w.__name__)
for call in (lambda: K().m(), lambda: f()(), lambda: top(1), lambda: K().n(2), lambda: f()(1)(2)):
    try:
        call()
    except TypeError as e:
        print(e)
class L:
    @reg
    def __repr__(self): return "L()"
    @reg
    def bad(self): return 1 / 0
print(L())
try:
    L().bad()
except ZeroDivisionError as e:
    print(e)
