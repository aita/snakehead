# error: 15:11: hold is claimed @noalloc (line 10), but this makes a big int, which allocates, of `top`, held as a machine integer whose range ([2**62, 2**62 + 3]) goes past the small ints
from snakehead.pragma import noalloc


class Held:
    def __init__(self) -> None:
        self.n = 0


@noalloc
def hold(h: Held, up: bool) -> None:
    top = 2**62
    if up:
        top = 2**62 + 3
    h.n = top
