# error: 6:2: @noraise twice
from snakehead import noraise


@noraise
@noraise
def f(x: int) -> int:
    return x
