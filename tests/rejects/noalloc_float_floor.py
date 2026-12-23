# error: 9:12: cells is claimed @noalloc (line 7), but this calls floor, which makes an int that has no range (`_floor(x)` is a built-in's result, which no rule gives a range), which may be a big int, which allocates (line 371)
import math

from snakehead import noalloc


@noalloc
def cells(x: float) -> int:
    return math.floor(x)


print(cells(1.5))
