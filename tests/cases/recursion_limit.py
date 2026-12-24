"""sys.setrecursionlimit() and sys.getrecursionlimit() (SPEC.md 4.3): the errors of a limit CPython
refuses, a lower limit, a higher one."""

import sys


def down(n: int) -> int:
    return 0 if n == 0 else 1 + down(n - 1)


def lowered(n: int) -> None:
    if n > 0:
        lowered(n - 1)
        return
    try:
        sys.setrecursionlimit(20)
    except RecursionError:
        print("20 is below the depth in use")


def main() -> None:
    print(sys.getrecursionlimit())
    for bad in [0, -5, 2**31, -(2**40)]:
        try:
            sys.setrecursionlimit(bad)
        except (ValueError, OverflowError) as e:
            print(type(e).__name__, e)
    lowered(50)
    sys.setrecursionlimit(100)
    print(sys.getrecursionlimit(), down(90))
    try:
        print(down(110))
    except RecursionError as e:
        print("RecursionError", e)
    sys.setrecursionlimit(5000)
    print(sys.getrecursionlimit(), down(150))


if __name__ == "__main__":
    main()
