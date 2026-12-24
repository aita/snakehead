# error: 7:21: f is claimed @noalloc (line 5), but this allocates a list
from snakehead.pragma import noalloc


@noalloc
def f(x: int) -> bool:
    return len(y := [x]) > 0
