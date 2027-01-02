# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Classes below list and dict: what they have of them, and what CPython reads past the class's own methods."""
class L(list):
    pass
class K(L):
    def __len__(self): return 99
    def first(self): return self[0]
class D(dict):
    def __getitem__(self, k): return "own " + str(super().__getitem__(k))
class E(dict):
    def __missing__(self, k): self[k] = v = [k]; return v
class NoInit(list):
    def __init__(self, a, b): self.a = a; self.append(b)
def show(f):
    try: print(f())
    except Exception as e: print(type(e).__name__, e)
k = K([3, 2, 1])
show(lambda: (len(k), k.first(), bool(k), list(k)))
show(lambda: sorted(k, key=lambda v: v))
d = D(a=1)
show(lambda: (d["a"], d.get("a"), list(d.values()), dict(d), d))
e = E(); e["x"].append(1)
show(lambda: (e, e["y"], len(e), "z" in e))
n = NoInit(1, 2)
show(lambda: (n, n.a, len(n)))
show(lambda: L([1]) + (2,))
show(lambda: [1] + L([2]))
show(lambda: L([1]) + L([2]))
show(lambda: type(L([1]) + [2]).__name__)
show(lambda: type(L([1]).copy()).__name__)
show(lambda: L([1, 2]) == L([1, 2]))
show(lambda: L([1, 2]) == (1, 2))
show(lambda: L([[1], [2]]) == [[1], [2]])
show(lambda: "%s %r" % (L([1]), L(["a"])))
show(lambda: L("abc").index("c"))
show(lambda: L([1, 2, 3]).count(2))
show(lambda: L([1, 2]) * 2)
show(lambda: 2 * L([1, 2]))
show(lambda: [isinstance(v, (list, dict)) for v in (L(), 1)])
show(lambda: [isinstance(v, (list, dict)) for v in (D(), 1)])
show(lambda: [isinstance(v, list) for v in ([], L(), K(), (), D())])
show(lambda: [isinstance(v, t) for v in ([], L(), D()) for t in (list, dict, tuple, L)])
show(lambda: [type(v) is list for v in ([], L())])
def match(v):
    match v:
        case [a, b]: return "two", a, b
        case {"a": x}: return "map", x
        case list(): return "list"
        case dict(): return "dict"
    return "none"
show(lambda: [match(v) for v in (L([1, 2]), L(), E(), D(a=1), [1, 2], (1, 2), 5)])
show(lambda: L(x * 2 for x in range(3)))
xs = L([3, 1, 2]); xs.sort(reverse=True); show(lambda: xs)
xs.reverse(); xs.insert(1, 9); show(lambda: (xs, xs.pop(1), xs)); xs.clear(); show(lambda: xs)
def swap(v): v[0], v[1] = v[1], v[0]
z = L([1, 2]); swap(z); show(lambda: z)
z += (5, 6); show(lambda: (type(z).__name__, z))
import copy
show(lambda: copy.deepcopy(z))
show(lambda: hash(z))
show(lambda: min(z) + max(z) + sum(z, 10))
show(lambda: enumerate(z) is None)
show(lambda: {**E(a=1), **D(b=2)})
show(lambda: D([("p", 1)]) | {"q": 2})
show(lambda: [v for v in map(str, z)] + list(filter(None, z)))
show(lambda: " ".join(L(["a", "b"])))
show(lambda: str(L()) + repr(E()))
