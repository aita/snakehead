"""sys.maxsize from the checker's sys module, against CPython 3.14's: the largest int (and list
index), 2**63 - 1 on a 64-bit build, which is the int Snakehead compiles (SPEC.md 3.3)."""

import sys


def main() -> None:
    print(sys.maxsize)
    print(sys.maxsize == 2**63 - 1, sys.maxsize > 0, type(sys.maxsize).__name__)
    print(sys.maxsize // 2, sys.maxsize - 1, sys.maxsize % 10)


if __name__ == "__main__":
    main()
