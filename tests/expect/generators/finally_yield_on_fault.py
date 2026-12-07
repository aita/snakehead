# expect: During handling of the above exception, another exception occurred
"""An operation's error passes a generator's finally that has a yield: the finally suspends
there with the error held, and the loop gets the value, as in CPython (C3; the caught
forms are in tests/cases/generator_finally_suspends.py). Here the finally raises again after its
yield: the second error is reported with the first as its context. Not compared with CPython:
the report's lines inside a generator wait for E3."""
from collections.abc import Iterator


def numbers(xs: list[int]) -> Iterator[int]:
    try:
        for i in range(3):
            yield xs[i]
    finally:
        print("finally")
        yield -1
        print("after the yield", xs[5])


def main() -> None:
    for n in numbers([1, 2]):
        print(n)


if __name__ == "__main__":
    main()
