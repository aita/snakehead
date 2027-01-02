# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""dict(x), {**x}, f(**x), update(x) and a mapping pattern of a class below dict with a __getitem__, keys() or get() of its own."""
class D(dict):
    def __getitem__(self, k): return "own"
class Ks(dict):
    def __getitem__(self, k): return "own"
    def keys(self): return ["q"]
class G(dict):
    def get(self, k, default=None): return "got"
def f(**kw): return kw
def m(v):
    match v:
        case {"a": x, **rest}: return x, rest
    return None
for c in (D, Ks, G):
    d = c(a=1, b=2)
    out = [dict(d), {**d}, f(**d), {"z": 0} | d, m(d)]
    e = {}; e.update(d); out.append(e)
    n = c(); n.update(d); out.append(sorted(n.items()))
    print(c.__name__, out)
class Low(D):
    pass
print(dict(Low(k=3)), dict(D(D(a=1))), D({"a": 1}).copy())
