# error: 17:20: last is claimed @noraise (line 11), but this may raise IndexError: `n - 1 < len(xs)` is not proven (line 16 calls shorten)
from snakehead.pragma import noraise


@noraise
def shorten(xs: list[int]) -> None:
    if xs:
        xs.pop()


@noraise
def last(xs: list[int]) -> int:
    n = len(xs)
    if n > 0:
        t = xs[n - 1]
        shorten(xs)
        return t + xs[n - 1]
    return 0


print(last([1]))
