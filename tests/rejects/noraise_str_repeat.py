# error: 7:12: line is claimed @noraise (line 5), but this may raise MemoryError
from snakehead import noraise


@noraise
def line(n: int) -> str:
    return "-" * n
