"""Evaluation order: C++ leaves the order of operands and arguments open, Python
goes left to right, so operands with side effects become named temporaries.

- arguments with side effects (named after their parameters);
- operands of an operator, keyword arguments evaluated in source order;
- `x op= f()` where f writes x: the target is read first;
- a comparison chain evaluates its middle operand once;
- calls that can raise become a temporary and a check, also under `and`.
"""


class Counter:
    def __init__(self) -> None:
        self.n = 0

    def bump(self, by: int) -> int:
        self.n += by
        return self.n


class Empty(Exception):
    pass


def trace(label: str, v: int) -> int:
    print("eval", label)
    return v


def pair(first: int, second: int) -> int:
    return first * 10 + second


def must(v: int) -> int:
    if v == 0:
        raise Empty()
    return v


def main() -> None:
    print(pair(trace("a", 1), trace("b", 2)))
    print(pair(second=trace("c", 3), first=trace("d", 4)))
    print(trace("e", 5) - trace("f", 6) * trace("g", 7))
    c = Counter()
    c.n += c.bump(5)
    print("counter", c.n)
    print(0 < c.bump(1) < 20, c.n)
    try:
        ok = trace("h", 1) > 0 and must(trace("i", 0)) > 0
        print("ok", ok)
    except Empty:
        print("empty")


if __name__ == "__main__":
    main()
