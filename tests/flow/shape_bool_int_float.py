# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
def show(*vs):
    return [(v, type(v).__name__) for v in vs]
t, f = True, False
print(show(t + t, t + 1, t + 1.5, -t, ~t, t & f, t | 1, t ^ t, t * 3, t / 2, t // 1, 7 // 2, 7 // 2.0, 7 % 2.5, 2 ** -1, 2 ** 0.5, 2 ** 2, abs(t), abs(-2), round(2.5), round(2.567, 1), round(t), int(t), float(1)))
print(show(1 if t else 2.0, 0 or 0.0, 0.0 or 0, "" or 5, 1 and 2.5, t and 1, f or f, divmod(7, 2), divmod(7.5, 2), pow(2, 3), pow(2, -1), pow(2.0, 3), max(1, 1.0), max(1.0, 1), min(f, 0), sum([t, t]), sum([1, 2.0]), sum([], 0.0)))
x = 0
for step in [1, True, 2.5, 3]:
    x += step
    print(show(x))
y = 1
for k in range(5):
    y = y / 1 if k == 3 else y * 2
print(show(y, 10 / 2, 10 // 2, 1e3, int(1e3), 3.0 == 3, hash(3.0) == hash(3), 1 == True))
d = {1: "int"}
d[1.0] = "float"
d[True] = "bool"
s = {1, 1.0, True, 0, False, 0.0}
print(d, s, [1, 2].index(1.0), [1.0, True].count(1), 1 in [1.0], True in {1: 0}, {0.0: 1}[False], sorted([2, 1.5, True, 0.5]))
def half(v):
    return v / 2, v // 2, v % 2, v * 2, -v
print(half(3), half(3.0), half(True), half(2 ** 70))
