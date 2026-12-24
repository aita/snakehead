"""An int past 64 bits given to a host's method that its stub claims @noraise (shapes.snkstub, Counter.plus):
the OverflowError of the call, tested for on its line. A @noraise function of the script's that may let it
out compiles, with a warning (noraise-claim)."""
from shapes import Counter, counter

from snakehead import noraise


@noraise
def passed_on(c: Counter, n: int) -> int:
    return c.plus(n)   # warned of


@noraise
def through(c: Counter, n: int) -> int:
    return passed_on(c, n) + 1   # warned of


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
    print(tested(c, n), caught(c, n))


def main() -> None:
    tries(5)
    tries(2**63 - 2)
    tries(2**70)
    print(sum([counter.plus(k) for k in range(5)]))


if __name__ == "__main__":
    main()
