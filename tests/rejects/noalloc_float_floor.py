# error: 9:12: cells is claimed @noalloc (line 7), but this calls floor, which makes an int of a float, which may be a big int, which allocates (a fixed-width conversion right around it, i32(...), makes none) (line 371)
import math

from snakehead import noalloc


@noalloc
def cells(x: float) -> int:
    return math.floor(x)


print(cells(1.5))
