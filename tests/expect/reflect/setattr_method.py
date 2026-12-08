# expect: AttributeError: 'Enemy' object attribute 'hit' is read-only
# expect-line: 19
"""SPEC.md 4.3 row 20: setattr() of a method's name shadows the method on CPython; compiled
code raises CPython's AttributeError for a slots=True class."""
from typing import Any


class Enemy:
    def __init__(self) -> None:
        self.hp = 3

    def hit(self) -> None:
        self.hp -= 1


def main() -> None:
    e = Enemy()
    v: Any = 5
    setattr(e, "h" + "it", v)


if __name__ == "__main__":
    main()
