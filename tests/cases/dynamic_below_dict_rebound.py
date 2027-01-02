# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""dict.m(self, ...) in a class below dict where self is another object, a mapping pattern with a __len__ of the class's own, and an
update() in a class below defaultdict."""
from collections import defaultdict


class D(dict):
    def __init__(self, *a):
        dict.__init__(self, *a)
        self["n"] = 1
    def m(self, o):
        def h(self, k): return dict.get(self, k)
        return h(o, "a"), h(self, "n"), dict.get(self, "n")
    def r(self, o):
        self = o
        return dict.get(self, "a")
    def l(self, os): return [dict.get(self, "a") for self in os], dict.get(self, "n")
    def f(self, os):
        for self in os: print(dict.get(self, "a"), dict.__len__(self))
d = D(); print(d.m({"a": 4}), d.r({"a": 5}), d.l([{"a": 6}, {}])); d.f([{"a": 7}, d]); print(D({"q": 1}))


class Zero(dict):
    def __len__(self): print("len"); return 0
class One(dict):
    def __len__(self): return 1
def matched(x):
    match x:
        case {"a": v, "b": w}: return v, w
        case {"a": v}: return v
        case {**r}: return "rest", r
        case _: return "no"
print(matched(Zero(a=1)), matched({"a": 1}), matched(One(a=1, b=2)), matched({"a": 1, "b": 2, "c": 3}), matched(3), matched([1]))


class X(defaultdict):
    def update(self, other=None, /, **kwds): print("own"); super().update(other or {}, **kwds)
x = X(int); x.update({"a": 1}, b=2); x["c"] += 1; print(dict(x)); defaultdict.update(x, {"q": 1}); dict.update(x, z=1); print(len(x))
