# error: 17:15: no overload of twice takes (Any): an Any argument must be narrowed first
from typing import Any, overload


@overload
def twice(x: int) -> int: ...
@overload
def twice(x: str) -> str: ...
def twice(x: int | str) -> int | str:
    if isinstance(x, int):
        return x * 2
    return x + x


def f(v: Any) -> None:
    if v is not None:
        print(twice(v))


def main() -> None:
    f(1)


if __name__ == "__main__":
    main()
