# error: 7:12: first is claimed @noraise (line 5), but this may raise IndexError: `len(xs) >= 1` is not proven
from snakehead.pragma import noraise


@noraise
def first(xs: list[int]) -> int:
    return xs[0]
