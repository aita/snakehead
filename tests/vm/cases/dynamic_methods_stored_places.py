# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Calls of a stored-over name in the places an expression may be: loops, conditions, comprehensions, generators, in one another."""


class A:
    def run(self, x=0, *rest):
        return "run", x, rest

    def gen(self):
        got = self.run((yield 1))
        yield got
        yield self.run(*(yield 2))

    def nest(self):
        return self.run(self.run(1)[1] + 1)[1:], [self.run(i + 1)[1] for i in range(3)], (lambda: self.run(len("ab")))()

    def loop(self, xs):
        n = 0
        for i in range(3):
            n += self.run(i * 2)[1]
        while self.run(n - 9)[1] < 0:
            n += 1
        return n, self.run(xs[0], xs[1]) if self.run(xs[0]) else None

    def cond(self, k):
        return k and self.run(k + 1) or self.run(k - 1)


class T:
    append = 5
    sort = None


def own(x=0, *rest):
    return "own", x * 2, rest


def on_any(xs, f):
    xs.append(f(1))
    xs.sort(key=lambda x: f(x))
    return xs


a = A()
for a in [A(), A()]:
    g = a.gen()
    print(next(g), g.send(5), next(g), g.send([1, 2]))
    print(a.nest(), a.loop([1, 2]), a.cond(0), a.cond(2))
    a.run = own
    g = a.gen()
    print(next(g), g.send(5), next(g), g.send([1, 2]))
    print(a.nest(), a.loop([1, 2]), a.cond(0), a.cond(2))
print(on_any([3, 1], lambda x: -x))
