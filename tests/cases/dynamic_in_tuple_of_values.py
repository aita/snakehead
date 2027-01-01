# SPDX-License-Identifier: MIT
# snakehead: mode=python
# `x in (a, b)` of any values: one object is in it whatever == says of it, as in every container.


class Never:
    def __eq__(self, o):
        return False

    def __hash__(self):
        return 1


class H:
    def __init__(self, a, b):
        self.a = a
        self.b = b

    def one(self):
        return self.a in (self.b,), self.a not in (self.b, 2)


def g(x, y):
    return x in (y, None)


n = float("nan")
o = Never()
for a, b in [(n, n), (o, o), ("a", "a"), (1, "a")]:
    print(H(a, b).one())
print(g(n, n), g(o, o), g("a", 1))
