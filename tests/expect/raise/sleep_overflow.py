# expect: OverflowError
# expect-line: 11
# expect-cpython: OverflowError
"""time.sleep() of a time past the clock's range raises OverflowError, as CPython's does, which
`except ValueError` does not catch (review)."""
import time


def nap(t: float) -> None:
    try:
        time.sleep(t)
    except ValueError:
        print("ValueError")


def main() -> None:
    nap(1e300)


if __name__ == "__main__":
    main()
