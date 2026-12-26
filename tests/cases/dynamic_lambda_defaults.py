# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""A lambda's default that is no constant: read when the lambda is made, one value for all its calls."""


def loop(n):
    fs = []
    for i in range(n):
        fs.append(lambda j=i: j * 10)
    return [f() for f in fs], [f(2) for f in fs], [f(j=3) for f in fs]


print(loop(3))


def callbacks(xs):
    out = {}
    for name, v in xs:
        out[name] = lambda x, v=v, name=name: f"{name}:{v}:{x}"
    return out


for k, c in callbacks([("a", 1), ("b", [2])]).items():
    print(k, c(0), c(1, v=5))


def shared(n):
    g = lambda x, acc=[], k=n + 1: [acc.append(x), len(acc), k][1:]
    h = lambda x, acc=[], k=n + 1: [acc.append(x), len(acc), k][1:]
    return g, h


g, h = shared(1)
print(g(1), g(2), h(1), g(1, []), h(2, k=0))
try:
    g()
except TypeError as e:
    print(e)


class A:
    def __init__(self, n):
        self.fs = {}
        for k in "abc"[:n]:
            self.fs[k] = lambda self=self, k=k: (k, len(self.fs))
        self.order = sorted(range(4), key=lambda v, n=n: (v % n, v))


a = A(3)
print([f() for f in a.fs.values()], a.order)
n = 7
add = lambda x, y=n: x + y
n = 8
print(add(1), list(map(add, [1, 2])))
