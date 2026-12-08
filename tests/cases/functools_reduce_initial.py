"""reduce(): the initial value is counted, not a None sentinel (CPython's None is a real initial).
An initial of another type is a compile-time error (tests/rejects)."""

from functools import reduce


def add(a: int, b: int) -> int:
    return a + b


def main() -> None:
    xs: list[int] = [1, 2]
    ys: list[int] = []
    print(reduce(add, xs))
    print(reduce(add, xs, 0))
    print(reduce(add, ys, 0))
    try:
        print(reduce(add, ys))
    except TypeError as e:
        print("TypeError", e)
    try:
        print(reduce(add, xs, 0, 5))
    except TypeError as e:
        print("TypeError", e)


if __name__ == "__main__":
    main()
