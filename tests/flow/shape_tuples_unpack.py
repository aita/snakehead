# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
def swap(a, b):
    return b, a
def stats(xs):
    return min(xs), max(xs), sum(xs) / len(xs)
x, y = swap(1, "a")
p = swap(2.5, None)
(a, b), c = swap([1], (2, "t"))
lo, hi, avg = stats([1, 2, 4])
flo, fhi, favg = stats([1.5, True, 2])
print(x * 2, y + 1, p, a, b, c, lo, hi, avg, flo, fhi, favg)
first, *rest = [1, "a", 2.5]
*init, last = (None, True)
print(first, rest, init, last, [u + v for u, v in [(1, 2), ("a", "b"), (1.5, 1)]], {k: v for k, v in [("a", 1), (1, "a")]}, [t[0] for t in [(1,), ("s", 2)]])
pts = [(1, 2), (3.5, "y"), ("x", None)]
for i, (u, v) in enumerate(pts):
    print(i, u, v, type(u).__name__)
def ret(k):
    if k == 0:
        return 1, 2
    if k == 1:
        return "one"
    return [k], None, 2.5
print(ret(0), ret(1), ret(2), len(ret(0)), len(ret(1)), ret(2)[0][0] + 1)
