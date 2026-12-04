# error: 5:14: constant expression does not fold to a 64-bit int (its value does not fit in 64 bits)
"""A constant power past 64 bits (review): a compile-time error, as a shift past 64 bits."""
from typing import Final

BIG: Final = 2 ** 64


def main() -> None:
    print(BIG)


if __name__ == "__main__":
    main()
