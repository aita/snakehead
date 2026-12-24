# error: 7:12: twice is claimed @noalloc (line 5), but this makes an int that has no range (`n` is a parameter of plain int), which may be a big int, which allocates
from snakehead.pragma import noalloc


@noalloc
def twice(n: int) -> int:
    return n + n
