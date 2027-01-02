# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A generator's send(), throw() and close() as attributes, and send() where no yield's value is read."""


def plain():
    n = 0
    while n < 3:
        yield n
        n += 1
    return "end"


def sends(g):
    out = []
    try:
        g.send(1)
    except TypeError as e:
        out.append(str(e))
    out.append(g.send(None))
    out.append(g.send(5))
    out.append(g.send("x"))
    for _ in range(2):
        try:
            g.send(3)
        except StopIteration as e:
            out.append((e.value, e.args))
    return out


print(sends(plain()), sends(x for x in [4, 5, 6]))


class It:
    def __iter__(self):
        return self

    def __next__(self):
        return 1


def has(x):
    return (
        [hasattr(x, n) for n in ("send", "throw", "close", "__next__", "zz")],
        getattr(x, "send", None) is None,
    )


print(has(plain()), has(iter([1])), has(It()), has(x for x in "a"))


def bound(x):
    s = x.send
    print(next(x), s(3), x.close.__name__)
    c = x.close
    c()
    print(list(x))


def values():
    print((yield 1))
    yield 2
    yield 3


bound(values())
