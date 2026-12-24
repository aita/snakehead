# error: 7:12: ratio is claimed @noraise (line 5), but this may raise ZeroDivisionError: `b != 0` is not proven
from snakehead.pragma import noraise


@noraise
def ratio(a: float, b: float) -> float:
    return a / b
