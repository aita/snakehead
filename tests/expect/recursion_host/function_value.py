# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through a host function that calls a function value (@reenters): no call of the
program is on the cycle, only the host's call back, and the depth goes on across the host's
entries."""
from hop import call


def again(n: int) -> None:
    call(again, n + 1)


def main() -> None:
    call(again, 0)
    print("not reached")


if __name__ == "__main__":
    main()
