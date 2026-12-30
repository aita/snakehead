# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
d = {"a": 1}
d.update({"b": "s"})
d.update(c=2.5)
d.update([("d", None)])
d.setdefault("e", [1])
xs = [1, 2]
xs.extend(["a"])
xs.extend(x * 1.5 for x in [1])
xs[0:1] = [None, True]
xs += ("t",)
xs.insert(0, 2 ** 70)
ys = sorted([3, 1.5, 2, True])
zs = list(zip([1, "a"], [2.5, None]))
ws = [x for pair in zs for x in pair]
ms = list(map(lambda v: v * 2, [1, "a", 2.5]))
fs = list(filter(None, [0, 1, "", "a", 0.0, 2.5, None, [], [0]]))
print(d, xs, ys, zs, ws, ms, fs)
def total(vals):
    t = 0
    for v in vals:
        t = t + v
    return t
print(total([1, 2]), total([1, 2.5]), total([True, True]), total(ys), total(d2 for d2 in [1, 2 ** 64]))
e = dict(zip("ab", [1, "x"]))
r = list(reversed([1, "a"]))
en = [(i, v) for i, v in enumerate(["a", 1])]
print(e, r, en, min([2, 1.5]), max([1, True]), max(1, 1.0), max(1.0, 1), min(True, 1), sum([1, 2.0]), sum([True, True]), sum([[1], [2]], []))
