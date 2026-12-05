# expect: ValueError: sleep length must be non-negative
# expect-line: 10
# expect-cpython: ValueError
"""time.sleep() of a negative length: CPython's ValueError, at the caller's line."""

import time


def main() -> None:
    time.sleep(-1.0)


if __name__ == "__main__":
    main()
