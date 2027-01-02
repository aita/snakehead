# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Values given by dynamic code to typed code's unions, and read back: lists, tuples of ints in them."""
import unions_held


def made(k):
    return unions_held.U([1, 2, 3 + k], [(4, "q"), (5 + k, "r")], {"a": "b"}, ([1, k], 2), [[1], [2, k]], (3, [(1, 0.5), (k, 1.5)]))


def one(u, i):
    y = u.x
    y.append(i)
    return y


for k in range(3):
    u = made(k)
    print(len(u.t), len(u.g), u.g[0], u.t[1], u.n, u.p)
    print(one(u, k), u.total())
    print(u.parts())
    print(u.total())
    print(u.x, u.t, u.d, u.g, u.n, u.p)
u = unions_held.U("s", 1, 2, 3, None, "p")
print(len(u.x), u.t, u.total(), u.parts())
rows = None
print(unions_held.show([(3, "c")], ([4], 5)))

print(unions_held.show(t=[(8, "z")]))
v = unions_held.U([1], [(4, "q")], 2, ([1], 2), None, "p")
print(len(v.t))
w = v.t
print(w[0], w[0][0] + 1, v.total())
