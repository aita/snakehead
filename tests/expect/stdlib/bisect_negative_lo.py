# expect: lo must be non-negative
"""bisect_left() with a negative lo: CPython's ValueError (a fault, raised by snakehead's
bisect.py)."""

from bisect import bisect_left


def main() -> None:
    print(bisect_left([1, 2, 3], 2, -1))


if __name__ == "__main__":
    main()
