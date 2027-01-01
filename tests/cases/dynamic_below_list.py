# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A class below list, with an __init__ and an append() of its own; a loop, a sort, an unpacking, json."""
class L(list): pass
class D(dict): pass
class M(list):
    def __init__(self, n):
        list.__init__(self, range(n)); self.n = n
    def total(self): return sum(self)
    def append(self, x): super().append(x * 2); return None
a = L(); a.append(3); a.append(1); a.extend([2, 5])
print(a, len(a), sorted(a), a[-1], 5 in a, list(a), [x for x in a], a == [3, 1, 2, 5], [3, 1, 2, 5] == a, type(a).__name__)
a.sort(); print(a, a.index(5), a.pop(), a.pop(0), a, a + [9], [9] + a, a * 2, bool(a), bool(L()))
print(isinstance(a, list), isinstance(a, L), isinstance([1], L), issubclass(L, list), max(a), sum(a), ",".join(map(str, a)))
m = M(4); m.append(10); print(m, m.total(), m.n, len(m), str(m), repr(m), f"{m}")
x, y = L([1, 2]); print(x, y, [0, *L([4, 5])])
for i, v in enumerate(L("ab")): print(i, v)
del m[0]; m[0] = 7; print(m); m += [1]; print(m, type(m).__name__)
d = D(a=1); d["b"] = 2; d.update({"c": 3})
print(d, len(d), d["a"], d.get("z"), "b" in d, list(d), dict(d), d == {"a": 1, "b": 2, "c": 3}, {**d}, sorted(d.items()), isinstance(d, dict))
print(tuple(L([1, 2])), set(L([1, 1])), L([1]) < L([2]), L([1]) != [1], [L([1])], {"k": D()}, any(L([0])), list(reversed(L([1, 2]))), list(zip(L([1]), L([2]))))
def f(*args, **kw): return args, kw
print(f(*L([1, 2]), **D(x=1)))
try: {L(): 1}
except TypeError as e: print(e)
try: L([1])[4]
except IndexError as e: print(e)
try: L([1]).remove(4)
except ValueError as e: print(e)
q = L([1, 2]); q.tag = "t"; print(q.tag, q)
import json
print(json.dumps(L([1, 2])), json.dumps(D(a=1)))
def grow(xs):
    while xs: v = xs.pop(0); yield v
print(list(grow(L([1, 2, 3]))))
