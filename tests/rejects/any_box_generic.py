# error: 11:14: an instance of a generic class could not be narrowed back
from typing import Any


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v


def f() -> None:
    x: Any = Box(1)
    del x


def main() -> None:
    f()


if __name__ == "__main__":
    main()
