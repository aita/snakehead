"""sys.setrecursionlimit() and sys.getrecursionlimit() (SPEC.md 4.3): the errors of a limit CPython
refuses, one that is too low where it is set, and how deep a recursion gets: no less than the limit says, and deeper
under a higher one. (The depth itself is no number of CPython's: the limit is reckoned in bytes of the stack.)"""

import sys


def down(n: int) -> int:
    return 0 if n == 0 else 1 + down(n - 1)


def lowered(n: int) -> None:
    if n > 0:
        lowered(n - 1)
        return
    try:
        sys.setrecursionlimit(1)
    except RecursionError:
        print("1 is below the depth in use")


reached = 0


def endless(n: int) -> int:
    global reached
    reached = n
    return endless(n + 1) + 1


def deepest() -> int:
    """How deep a recursion without an end gets"""
    try:
        endless(0)
    except RecursionError as e:
        print("RecursionError", e)
    return reached


def main() -> None:
    print(sys.getrecursionlimit())
    for bad in [0, -5, 2**31, -(2**40)]:
        try:
            sys.setrecursionlimit(bad)
        except (ValueError, OverflowError) as e:
            print(type(e).__name__, e)
    lowered(180)
    default = deepest()
    sys.setrecursionlimit(50)
    low = deepest()
    sys.setrecursionlimit(100)
    print(sys.getrecursionlimit(), down(90))
    middle = deepest()
    print(low >= 40, low < middle < default, middle == deepest())
    sys.setrecursionlimit(5000)
    print(sys.getrecursionlimit(), down(150), deepest() >= default)


if __name__ == "__main__":
    main()
