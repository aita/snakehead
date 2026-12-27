# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class A:
    def __init__(self, v):
        self.v = v
class B:
    def __init__(self, v):
        self.v = v
    def __eq__(self, o):
        return isinstance(o, B) and o.v == self.v
a1, a2, b1, b2 = A(1), A(1), B(1), B(1)
vals = [a1, a2, b1, b2, 1, 1.0, True, "1", None, [1], (1,)]
rows = []
for x in vals:
    rows.append("".join("=" if x == y else "." for y in vals) + " " + "".join("i" if x is y else "." for y in vals))
print(rows)
print(a1 == a1, a1 != a2, a1 in [a2], a1 in [a1], b1 in [b2], [a1].index(a1), [a1, a2].count(a2), b1 != b2, a1 == 1, 1 == a1, None == a1, a1 is not None)
def same(x, y):
    return x == y, x is y, x != y
print(same(a1, a1), same(a1, a2), same(b1, b2), same(1, 1.0), same(1, True), same("a", "a"), same(None, None), same(a1, None), same([1], [1]))
