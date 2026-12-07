# expect: ZeroDivisionError
"""An operation's error passes a generator's finally that has a yield from: the finally runs it
with the error held, handing the inner generator's values to the loop, and goes on after it, as
in CPython (C3): what comes after it (here a second error) runs, and is reported with the
first as its context. Not compared with CPython: the report's lines inside a generator wait for
E3."""
from collections.abc import Generator, Iterator


def inner(n: int) -> Generator[int, None, int]:
    print("inner runs")
    yield n
    return n


def numbers(xs: list[int]) -> Iterator[int]:
    try:
        for i in range(3):
            yield xs[i]
    finally:
        print("finally")
        r = yield from inner(len(xs))
        print("after the yield from", r // (len(xs) - 2))


def main() -> None:
    for n in numbers([1, 2]):
        print(n)


if __name__ == "__main__":
    main()
