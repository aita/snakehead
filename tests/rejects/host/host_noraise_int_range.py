# error: 11:16: f is claimed @noraise (line 7), but this gives k of the host method Counter.plus an int that may be past 64 bits
from shapes import Counter

from snakehead.pragma import noraise


@noraise
def f(c: Counter, n: int) -> int:
    if n < 100:
        # (nothing says how small it is)
        return c.plus(n)
    return c.plus(100)
