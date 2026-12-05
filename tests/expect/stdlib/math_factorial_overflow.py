# expect: OverflowError
"""math.factorial(21) passes 64 bits: an OverflowError fault, where CPython gives the larger
int (COMPILER.md, Standard modules: Snakehead's ints are 64-bit)."""

import math


def main() -> None:
    print(math.factorial(21))


if __name__ == "__main__":
    main()
