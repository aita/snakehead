# error: 2:29: from collections.abc import Sized is not supported yet: write the type the values have (list[T], dict[K, V], set[T], str)
from collections.abc import Sized


def f(a: Sized) -> int:
    return len(a)


print(f([1]))
