# expect: TypeError: field 'v' of 'Box': expected int, got str
"""A field of type Any narrowed by isinstance, then changed by a call before it is read
(mypy does not see it either): read again, it is a TypeError (SPEC.md 4.3 row 10)."""
from typing import Any


class Box:
    def __init__(self) -> None:
        self.v: Any = 1

    def change(self) -> int:
        self.v = "text"
        return 0


def main() -> None:
    b = Box()
    if isinstance(b.v, int):
        n = b.change()
        print(b.v + n)


if __name__ == "__main__":
    main()
