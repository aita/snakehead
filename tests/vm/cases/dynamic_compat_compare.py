# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Untyped floats and ints compared, negative and past 53 bits too, a nan and the infinities
def a(x):
    return x
nan = float("nan")
inf = float("inf")
for x in [-1.0, 1.0, -1.5, 0.0, -0.0, 2.0**53, -(2.0**63), 2.0**70, -(2.0**70), nan, inf, -inf]:
    for y in [-1, 1, 0, -2, 2**53, 2**53 + 1, -(2**63), 2**70, -(2**70), 2**70 + 1, True]:
        print(a(x) == y, a(x) != y, a(x) < y, a(x) <= y, a(x) > y, a(x) >= y, a(y) == x, a(y) < x, a(y) >= x, end=" ")
    print(x)
print({-1.0: "a"}.get(a(-1)), a(-1) in a([-1.0]), a([-1.0]) == [-1], max(a([-1, -0.5])), sorted(a([-1, -1.5, 0.5, 0, -2])))
