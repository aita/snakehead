# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What is sent to a generator goes to the one it yields from, also where the value of the `yield from` is not used."""


def acc():
    t = 0
    while True:
        x = (yield t)
        if x is not None:
            t += x


def twice():
    yield from acc()


def given():
    yield 1
    n = yield from acc()
    print(n)


def deep():
    yield from twice()


def only_iterates():
    yield from [1, 2]
    yield from range(2)


def plain():
    yield 1
    yield 2


def over_plain():
    yield from plain()


def mixed():
    yield from plain()
    yield from acc()


h = twice()
print(next(h), h.send(4), next(h))
d = deep()
print(next(d), d.send(4), d.send(5))
g = given()
print(next(g), next(g), g.send(3))
print(list(only_iterates()), list(over_plain()))
p = over_plain()
print(next(p), p.send(9))
m = mixed()
print(next(m), m.send(7), next(m), m.send(7))
