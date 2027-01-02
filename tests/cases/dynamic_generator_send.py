# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""send() on a generator of dynamic code, and what its end says."""


def echo():
    x = yield 1
    print("got", x)
    y = yield x
    print("got", y)
    return 7


def main():
    g = echo()
    try:
        g.send(1)
    except TypeError as e:
        print(e)
    print(next(g))
    print(g.send("s"))
    try:
        g.send([3])
    except StopIteration as e:
        print("stop", e.value)
    try:
        next(g)
    except StopIteration as e:
        print("stop", e.value)
    for v in echo():
        print(v)
    h = echo()
    print(h.send(None), next(h))
    try:
        next(h)
    except StopIteration as e:
        print("stop", e.value)
    print(sum(1 for _ in echo()))


main()
