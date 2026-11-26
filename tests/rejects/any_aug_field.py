# error: 12:9: an augmented assignment to a narrowed field is not supported yet
from typing import Any


class C:
    def __init__(self) -> None:
        self.v: Any = 1


def f(c: C) -> None:
    if isinstance(c.v, int):
        c.v += 1


def main() -> None:
    f(C())


if __name__ == "__main__":
    main()
