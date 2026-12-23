# error: 6:38: the built-in float as a default value is not supported yet
# snakehead: dynamic
"""A built-in as a default value of a parameter with a hint, which stays what the hint says."""
from collections.abc import Callable

def f(kind: Callable[[int], float] = float):
    return kind(3)


print(f())
