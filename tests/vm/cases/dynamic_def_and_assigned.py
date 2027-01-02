# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A name that a def or a class statement binds and another statement too
f1 = 1
print(f1)
def f1(): return 2
print(f1())
def f3(): return 2
print(f3())
f3 = 3
print(f3)
try: 1/0
except Exception as f5: print(f5)
def f5(): return 4
print(f5())
def d(g): return lambda: g() + 1
def f6(): return 2
f6 = d(f6)
print(f6())
def f7(): return 2
def h7(): return f7()
print(h7())
f7 = None
print(f7)
class A7: pass
A7 = A7()
print(type(A7).__name__)
def f8(): return 2
def h8():
    global f8
    f8 = lambda: 3
print(f8()); h8(); print(f8(), f8.__name__)
def fact(n): return 1 if n < 2 else n * fact(n - 1)
print(fact(5))
import functools
fact = functools.lru_cache(None)(fact)
print(fact(6), fact.cache_info().hits)
def o():
    def i(): return 1
    j = i
    i = 5
    return i, j()
print(o())
try:
    from json import dumps
except ImportError:
    def dumps(x): return 'own'
print(dumps([1]))
class B:
    def m(self): return 1
B.m2 = B.m
print(B().m())
if True:
    def z(): return 1
else:
    z = None
print(z())
