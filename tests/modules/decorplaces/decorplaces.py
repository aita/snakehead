"""A traceback names a decorator's wrapper, and another module's function on its line."""
import placelib
from collections.abc import Callable


def d(f: Callable[[int], int]) -> Callable[[int], int]:
    def wrapped(x: int) -> int:
        return f(x)

    return wrapped
@d
def f(x: int) -> int:
    return placelib.f(x)


print(f(1))
print(f(2))
