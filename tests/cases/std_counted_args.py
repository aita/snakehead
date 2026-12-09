"""functools.reduce and itertools.islice count their optional arguments. Written
out, a wrong count is a compile-time error, as mypy reports it (tests/rejects/reduce_arity*.py,
islice_arity_*.py); spread from a list, the count is known when the call runs, and the
TypeError is CPython's. reduce takes `initial=` by keyword, as CPython 3.14 does."""
import functools
import itertools
from functools import reduce
from itertools import islice


def add(a: int, b: int) -> int:
    return a + b


def main() -> None:
    xs = [1, 2, 3]
    print(reduce(add, xs, initial=5))
    print(functools.reduce(add, xs, initial=7))
    empty: list[int] = []
    print(reduce(add, empty, initial=0))
    one: list[int] = [0]
    print(reduce(add, xs, *one))
    two: list[int] = [1, 2]
    try:
        print(reduce(add, xs, *two))
    except TypeError as e:
        print("TypeError", e)
    stop: list[int | None] = [2]
    for x in islice(xs, *stop):
        print(x)
    four: list[int | None] = [1, 2, 3, 4]
    try:
        for x in islice(xs, *four):
            print(x)
    except TypeError as e:
        print("TypeError", e)
    for x in itertools.islice(xs, 1, None):
        print(x)


if __name__ == "__main__":
    main()
