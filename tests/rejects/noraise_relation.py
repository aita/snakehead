# error: 9:13: at is claimed @noraise (line 5), but this may raise IndexError: `i < len(xs)` is not proven: it may be len(xs)
from snakehead.pragma import noraise


@noraise
def at(xs: list[int], i: int) -> int:
    x = 0
    if 0 <= i <= len(xs):
        x = xs[i]
    return x


print(at([1], 0))
