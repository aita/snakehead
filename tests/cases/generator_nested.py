"""Generators nested in functions: one reading a parameter and a local of the function it is
in (read when it is made, as a closure reads them), one with a finally closed by a loop's
break, one returned from the function and resumed after it returned, one nested two levels
deep, and one with send()."""
from collections.abc import Callable, Generator, Iterator


def scaled(xs: list[int], k: int) -> list[int]:
    offset = k * 100

    def each(extra: int) -> Iterator[int]:
        for x in xs:
            yield x * k + offset + extra

    return [y for y in each(1)]


def first_two(xs: list[str]) -> None:
    label = "item"

    def walk() -> Iterator[str]:
        try:
            for x in xs:
                yield f"{label} {x}"
        finally:
            print("walk closed")

    n = 0
    for s in walk():
        print(s)
        n += 1
        if n == 2:
            break


def make_counter(start: int) -> Callable[[int], Iterator[int]]:
    def count(n: int) -> Iterator[int]:
        for i in range(n):
            yield start + i

    return count


def outer(names: list[str]) -> None:
    prefix = ">"

    def middle() -> None:
        def inner() -> Iterator[str]:
            for n in names:
                yield prefix + n

        for s in inner():
            print(s)

    middle()


def averages() -> None:
    scale = 2.0

    def avg() -> Generator[float, float, None]:
        total = 0.0
        n = 0
        while True:
            x = yield total / n * scale if n > 0 else 0.0
            if x is None:
                raise TypeError("sent nothing")
            total += x
            n += 1

    g = avg()
    print(next(g))
    print(g.send(1.0))
    print(g.send(3.0))


def main() -> None:
    print(scaled([1, 2, 3], 2))
    first_two(["a", "b", "c"])
    c = make_counter(10)
    for v in c(3):
        print("count", v)
    outer(["x", "y"])
    averages()


if __name__ == "__main__":
    main()
