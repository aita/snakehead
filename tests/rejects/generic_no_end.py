# error: 7:33: passes deep a type made from its own type parameter T
# CPython has no instances of a generic function: the call runs. Compiled, deep[int] calls
# deep[list[int]], which calls deep[list[list[int]]], with no end.


def deep[T](x: T, n: int) -> int:
    return 0 if n == 0 else 1 + deep([x], n - 1)


print(deep(1, 3))
