# expect: ValueError: Stop argument for islice() must be None or an integer: 0 <= x <= sys.maxsize.
"""islice() with a negative stop: CPython's ValueError when it is called, before any element."""

from itertools import islice


def main() -> None:
    print("before")
    it = islice([1, 2, 3], -1)
    print("not reached", next(it))


if __name__ == "__main__":
    main()
