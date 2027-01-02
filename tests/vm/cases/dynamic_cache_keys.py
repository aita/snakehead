# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""functools.cache's keys, as CPython's _make_key, and == of dicts' classes and of objects of two classes"""
from functools import cache, lru_cache
from collections import Counter, OrderedDict, defaultdict
@cache
def kind(x): return type(x).__name__
print(kind(1), kind(True), kind(1.0), kind("1"))
@cache
def k2(*a, **k): return (a, k)
print(k2(1, a=2), k2((1,), (("a", 2),)), k2(1), k2((1,)), k2(True), k2(1, 2), k2(1.0, 2), k2(a=1, b=2), k2(b=2, a=1), k2.cache_info())
@lru_cache(maxsize=2, typed=True)
def k3(x): return type(x).__name__
print(k3(1), k3(1.0), k3(True), k3.cache_info())
print(Counter("aab") == {"a": 2, "b": 1}, {"a": 2, "b": 1} == Counter("aab"), [Counter("a")] == [{"a": 1}], Counter("a") == Counter("ab"), Counter(a=1) == Counter(a=1, b=0), Counter("a") != {"a": 1})
print(OrderedDict(a=1) == {"a": 1}, {"a": 1} == OrderedDict(a=1), defaultdict(int, a=1) == {"a": 1}, {"a": 1} == defaultdict(int, a=1), Counter("a") == OrderedDict(a=1), Counter("a") == 3)
class A: pass
class B(A): pass
class D: pass
print(A() == B(), A() is D(), A() != D(), D() in [A()], A() == 3)
a = A()
print(a == a, a is a, a == None)
