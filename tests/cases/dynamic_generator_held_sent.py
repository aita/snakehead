# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""send() to generators held as values of any type, where what they are sent has a type of its own."""


def acc():
    t = 0
    while True:
        x = (yield t)
        if x is not None:
            t += x


def hinted():
    yield from acc()


g = acc()
print(next(g), g.send(5))
xs = [g, "a"]
h = xs[0]
print(h.send(None), h.send(2))
k = [hinted(), 1][0]
print(next(k), k.send(None), k.send(3))
print(k.send(4), next(k))
try:
    [hinted(), 1][0].send(3)
except TypeError as e:
    print(e)


def names():
    got = ""
    while True:
        got = (yield got) or "none"


def shown(x):
    return [next(x), x.send("a"), x.send(None), x.send("b")]


n = names()
print(next(n), n.send("q"))
print(shown([names(), 2][0]))
