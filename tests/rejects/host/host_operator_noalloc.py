# error: 9:12: g is claimed @noalloc (line 7), but this calls the host method Vec.__add__
from snakehead.pragma import noalloc

from vectors import Vec


@noalloc
def g(v: Vec, w: Vec) -> Vec:
    return v + w
