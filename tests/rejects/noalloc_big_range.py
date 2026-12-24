# error: 8:12: square is claimed @noalloc (line 5), but this may make an int outside the small range ([0, 79228162514263774643590529025]), a big int, which allocates
from snakehead.pragma import noalloc


@noalloc
def square(n: int) -> int:
    low = n & 0xFFFFFFFFFFFF
    return low * low
