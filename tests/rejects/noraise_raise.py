# error: 8:9: check is claimed @noraise (line 5), but this raises ValueError
from snakehead.pragma import noraise


@noraise
def check(n: int) -> int:
    if n < 0:
        raise ValueError("negative")
    return n
