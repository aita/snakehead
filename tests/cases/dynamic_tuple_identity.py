# SPDX-License-Identifier: MIT
# snakehead: dynamic
# `is` and id() are asked of tuples here, so each stays one object wherever it goes.
import operator
class P:
    def __init__(self, pos):
        self.pos = pos
def pick(k, a, b):
    return a if k else b
p = (1, 2)
b = P(p)
c = P("s")
xs = [p, "x"]
print(b.pos is p, xs[0] is p, xs[0] is b.pos, pick(1, p, "z") is p)
print(operator.is_(xs[0], p), id(xs[0]) == id(p), c.pos == "s")
