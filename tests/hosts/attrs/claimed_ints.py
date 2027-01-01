"""An int past 64 bits given to a host's method that its stub claims @noraise (shapes.stubgen.py, Counter.plus):
the OverflowError of the call, tested for on its line. A @noraise function of the script's
gives it only ints that fit: constants, those its ranges show to, or in a try."""
from shapes import Counter, counter

from snakehead.pragma import noraise


@noraise
def total(c: Counter, n: int) -> int:
    """Through another function that keeps its claim by its ranges."""
    k = min(max(n, -500), 500)
    return tested(c, k) + sum([c.plus(i) for i in range(4)])


def passed_on(c: Counter, n: int) -> int:
    return c.plus(n)


def through(c: Counter, n: int) -> int:
    return passed_on(c, n) + 1


@noraise
def tested(c: Counter, n: int) -> int:
    if 0 <= n < 1000:
        return c.plus(n)
    return c.plus(-1) + c.plus(len("abc"))


@noraise
def caught(c: Counter, n: int) -> int:
    try:
        return c.plus(n)
    except OverflowError:
        return -1


def tries(n: int) -> None:
    c = Counter()
    c.bump()
    try:
        print("plus", c.plus(n))
    except OverflowError as e:
        print("OverflowError:", e)
    try:
        print("through", through(c, n))
    except ArithmeticError as e:
        print("OverflowError:", e)
    print(tested(c, n), caught(c, n), total(c, n))


def main() -> None:
    tries(5)
    tries(2**63 - 2)
    tries(2**70)
    print(sum([counter.plus(k) for k in range(5)]))


if __name__ == "__main__":
    main()
