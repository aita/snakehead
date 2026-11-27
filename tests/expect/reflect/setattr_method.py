# expect: TypeError: 'hit' is a method of 'Enemy': setattr() would shadow it
# expect-line: 19
"""section 6: setattr() of a method's name shadows the method on CPython; compiled code
faults."""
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
