# SPDX-License-Identifier: MIT
# A generic overload's implementation where a comprehension's variable, a lambda's or a nested
# function's parameter has the name of a parameter: isinstance() asks about that one there.
from typing import overload


@overload
def count[T](x: list[T], y: int) -> int: ...
@overload
def count[T](x: dict[str, T], y: int) -> int: ...
def count[T](x: list[T] | dict[str, T], y: int) -> int:
    mixed: list[int | str] = [1, "a", 2, "b", "c"]
    texts = [1 for y in mixed if isinstance(y, str)]
    is_text = {i: isinstance(y, str) for i, y in enumerate(mixed)}
    any_int = any(isinstance(y, int) for y in mixed)

    def told(y: int | str) -> bool:
        return isinstance(y, str)

    return y * 1000 + len(texts) * 100 + sum(1 for v in is_text.values() if v) * 10 + (1 if any_int else 0) + (5 if told("a") else 0) + len(x)


def main() -> None:
    print(count([1, 2], 3))
    print(count({"a": 1}, 4))


main()
