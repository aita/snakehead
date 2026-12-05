# expect: ValueError: -inf + inf in fsum
# expect-cpython: ValueError
# expect-cpython-line: any
"""math.fsum() of both infinities: CPython's ValueError, reported at the line of Snakehead's
math.py (CPython's math is C, so its traceback names the caller's line)."""

import math


def main() -> None:
    print(math.fsum([math.inf, 1.0, -math.inf]))


if __name__ == "__main__":
    main()
