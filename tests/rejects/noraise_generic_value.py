# error: 16:12: f is claimed @noraise (line 14), but this may raise ValueError
# The class a generic function is given where it is a function value, as where it is called
from collections.abc import Callable

from snakehead.pragma import noraise


class Bad:
    def __hash__(self) -> int:
        raise ValueError("no hash")


# (called nowhere by its name)
@noraise
def f[T](x: T) -> int:
    return hash(x)


g: Callable[[Bad], int] = f
print(g(Bad()))
