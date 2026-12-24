# error: 6:2: @noraise twice
from snakehead.pragma import noraise


@noraise
@noraise
def f(x: int) -> int:
    return x
