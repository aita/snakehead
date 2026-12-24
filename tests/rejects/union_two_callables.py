# error: 6:10: two Callable types in a union: isinstance could not tell them apart

from typing import Callable


def f(x: Callable[[int], str] | Callable[[str], str]) -> int:
    return 1


print(f(lambda n: "a"))
