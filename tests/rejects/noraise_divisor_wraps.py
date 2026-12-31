# error: 9:9: f is claimed @noraise (line 7), but this may raise ZeroDivisionError
# snakehead: int=native
# (whose 2**64 is 0)
from snakehead.pragma import noraise


@noraise
def f(x: int) -> int:
    y = x % 2**64
    return y
