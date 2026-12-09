# error: 15:5: __ne__ takes a Sub here, but a != of Base objects calls it (through the __ne__ Base has from object) with any Base: not supported
from typing import Any


class Base:
    def __init__(self, v: int) -> None:
        self.v = v

    def __eq__(self, other: Any) -> bool:
        return isinstance(other, Base) and self.v == other.v


class Sub(Base):
    # (was a C++ compile error, the default __ne__ of Base naming Sub before it is declared)
    def __ne__(self, other: "Sub") -> bool:
        return self.v != other.v


def main() -> None:
    a: Base = Sub(1)
    print(a != Base(1))


main()
