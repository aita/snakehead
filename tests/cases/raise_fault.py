"""raise of built-in exceptions that are faults, in user code (decision 2), on paths this
program does not take: argument checks, a function whose last statement is the raise, and a
try whose handler names a user exception (it could not catch the fault under CPython either).
tests/expect/raise covers the stops themselves."""

import math


class Empty(Exception):
    pass


def checked_sqrt(x: float) -> float:
    if x < 0:
        raise ValueError(f"math domain error: {x}")
    return math.sqrt(x)


def kind(n: int) -> str:
    if n == 0:
        return "zero"
    if n > 0:
        return "positive"
    if n < 0:
        return "negative"
    raise RuntimeError("unreachable")


def first(xs: list[int]) -> int:
    if not xs:
        raise Empty()
    if xs[0] < 0:
        raise IndexError("negative head")
    return xs[0]


def pick(d: dict[str, int], k: str) -> int:
    if k in d:
        return d[k]
    raise KeyError(k)


def main() -> None:
    print(checked_sqrt(16.0))
    print(kind(3), kind(0), kind(-2))
    print(pick({"a": 1, "b": 2}, "b"))
    for xs in [[4, 5], []]:
        try:
            print(first(xs))
        except Empty:
            print("empty")
        finally:
            print("checked", len(xs))


if __name__ == "__main__":
    main()
