# snakehead: mode=python
"""The TypeError of a value that is no iterable, by where it is spread, unpacked or assigned."""
def t(g):
    try: print(g())
    except TypeError as e: print(e)
def f(*a): return a
def h(x, xs):
    t(lambda: [*x])
    t(lambda: (*x,))
    t(lambda: {*x})
    t(lambda: f(1, *x))
    def s(): xs[1:] = x
    t(s)
    def s2(): xs[::2] = x
    t(s2)
    def u():
        a, b = x
    t(u)
    def u2():
        a, *b = x
    t(u2)
    t(lambda: list(x))
    t(lambda: xs + x)
    def e(): xs.extend(x)
    t(e)
    def e2():
        nonlocal xs
        xs += x
    t(e2)
h(1, [1, 2, 3])
h(None, [1, 2, 3])
h(1.5, [1, 2, 3])
