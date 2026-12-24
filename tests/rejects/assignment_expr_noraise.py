# error: 7:18: f is claimed @noraise (line 5), but this may raise IndexError
from snakehead.pragma import noraise


@noraise
def f(xs: list[int]) -> bool:
    return (y := xs[3]) > y - 1
