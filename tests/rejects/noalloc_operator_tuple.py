# error: 7:12: chained is claimed @noalloc (line 5), but this allocates a tuple
from snakehead.pragma import noalloc


@noalloc
def chained(a: tuple[int, ...], b: tuple[int, ...]) -> tuple[int, ...]:
    return a + b


print(chained((1,), (2,)))
