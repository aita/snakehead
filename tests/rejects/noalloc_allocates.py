# error: 7:12: step is claimed @noalloc (line 5), but this allocates a list
from snakehead.pragma import noalloc


@noalloc
def step(x: int) -> list[int]:
    return [x, x]
