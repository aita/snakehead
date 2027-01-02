# snakehead: mode=python
"""What `*x` or `**x` spreads is read before a later item runs, which may change it."""


def show(*a, **k):
    print(a, k)


def f(xs, d):
    def g(v):
        xs.append(v)
        d["n" + str(v)] = v
        return v

    show(*xs, g(3))
    show(*xs, *[g(4)])
    print([*xs, g(5)], (*xs, g(6)), g(7))
    show(**d, z=g(8))
    print({**d, "q": g(9)})
    show(g(1), *xs, g(2))
    show(xs, g(10))


f([1, 2], {"a": 1})
