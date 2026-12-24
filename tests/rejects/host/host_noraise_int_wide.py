# error: 11:16: f is claimed @noraise (line 7), but this gives k of the host method Counter.plus an int that may be past 64 bits
from shapes import Counter

from snakehead import noraise


@noraise
def f(c: Counter, n: int) -> int:
    if -2**62 <= n <= 2**62:
        # (a range is known, and is wider than 64 bits)
        return c.plus(n * 4)
    return 0
