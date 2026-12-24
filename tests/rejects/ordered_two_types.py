# error: 10:16: expected int, got str
from snakehead.types import Ordered


def least[T: Ordered](a: T, b: T) -> T:
    return a if a < b else b


# mypy accepts it; CPython raises TypeError
print(least(1, "a"))
