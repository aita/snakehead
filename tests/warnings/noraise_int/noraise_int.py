"""A @noraise function that gives a host's method claimed @noraise an int that may be past 64 bits: it
may let out the call's OverflowError, and is warned of, not refused (tests/hosts/attrs/claimed_ints.py runs)."""
from shapes import Counter

from snakehead import noraise


@noraise
def passed_on(c: Counter, n: int) -> int:
    return c.plus(n)


@noraise
def through(c: Counter, n: int) -> int:
    return passed_on(c, n)


@noraise
def fits(c: Counter, n: int) -> int:
    if 0 <= n < 1000:
        return c.plus(n)
    try:
        return c.plus(n) + c.plus(-1)
    except OverflowError:
        return c.plus(len("abc"))


def main() -> None:
    c = Counter()
    print(passed_on(c, 1), through(c, 2), fits(c, 3))


if __name__ == "__main__":
    main()
