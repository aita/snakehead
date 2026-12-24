# error: 9:12: f is claimed @noraise (line 7), but this calls dividing, which may raise ZeroDivisionError: `divisor != 0` is not proven (line 4)
from lib.dividing import dividing

WORDS = "what stands where the divisor does in the other module"
from snakehead import noraise

@noraise
def f(a: int, b: int) -> int:
    return dividing(a, b)
