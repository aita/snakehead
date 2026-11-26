# expect: IndexError
# expect-not: ZeroDivisionError
"""A fault runs a generator's finally, which stops at a yield from: a fault cannot be held
where the generator would suspend, and what follows would need the inner generator's
result. What the yield from is given is evaluated (the inner generator is made, not run);
what comes after it (here a second fault) does not run. CPython would hand the inner
generator's values to the loop first, so this is not a case compared with CPython."""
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
