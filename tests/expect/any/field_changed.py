# expect: TypeError: an Any narrowed by isinstance() holds another type where it is read
"""A field of type Any narrowed by isinstance, then changed by a call before it is read
(mypy does not see it either): read again, it is a fault."""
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
