# error: 21:12: k is claimed @noraise (line 19), but this calls g, which calls f, which gives k of the host method Counter.plus an int that may be past 64 bits
from shapes import Counter

from snakehead.pragma import noraise


def f(c: Counter, n: int) -> int:
    if n == 0:
        return g(c, 1)
    return c.plus(n)


def g(c: Counter, n: int) -> int:
    return f(c, n - 1) if n < 5 else 0


# (what g lets out is found through f, which calls g)

@noraise
def k(c: Counter) -> int:
    return g(c, 3)
