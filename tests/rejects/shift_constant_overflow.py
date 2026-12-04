# error: 6:14: constant expression does not fold to a 64-bit int (its value does not fit in 64 bits)
"""A constant shift that does not fit in 64 bits: a compile-time error, as a constant
product that overflows is (CPython's int is unbounded)."""
from typing import Final

BIG: Final = 1 << 64


def main() -> None:
    print(BIG)


if __name__ == "__main__":
    main()
