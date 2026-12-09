"""reduce(): the initial value is counted, not a None sentinel (CPython's None is a real initial).
An initial of another type is a compile-time error (tests/rejects), and so is a call of
the wrong arity whose arguments are all written out (tests/rejects/reduce_arity.py, as mypy);
with a `*` argument the count is CPython's run-time TypeError. `initial=` is taken by keyword,
as CPython 3.14 takes it."""

from functools import reduce


def add(a: int, b: int) -> int:
    return a + b


def main() -> None:
    xs: list[int] = [1, 2]
    ys: list[int] = []
    print(reduce(add, xs))
    print(reduce(add, xs, 0))
    print(reduce(add, ys, 0))
    print(reduce(add, xs, initial=10))
    print(reduce(add, ys, initial=0))
    try:
        print(reduce(add, ys))
    except TypeError as e:
        print("TypeError", e)
    try:
        extra: list[int] = [0, 5]
        print(reduce(add, xs, *extra))
    except TypeError as e:
        print("TypeError", e)


if __name__ == "__main__":
    main()
