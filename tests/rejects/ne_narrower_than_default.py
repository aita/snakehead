# error: 15:22: Argument 1 of "__ne__" is incompatible with supertype "object"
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
