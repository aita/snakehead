"""Traceback entries of generator frames: the raising generator's, one delegating by a for
loop's, next() and a for loop as the callers, and an __exit__'s traceback."""
from collections.abc import Iterator
from types import TracebackType


def lines(tb: TracebackType | None) -> list[int]:
    out: list[int] = []
    while tb is not None:
        out.append(tb.tb_lineno)
        tb = tb.tb_next
    return out


def gen(n: int) -> Iterator[int]:
    yield 1
    x = 10 // n
    yield x


def gen2(n: int) -> Iterator[int]:
    for v in gen(n):
        yield v + 1


class Guard:
    def __enter__(self) -> "Guard":
        return self

    def __exit__(self, t: type[BaseException] | None, v: BaseException | None, tb: TracebackType | None) -> bool:
        print("exit", lines(tb), tb is None)
        return False


class BadEnter:
    def __enter__(self) -> "BadEnter":
        raise RuntimeError("enter")

    def __exit__(self, t: type[BaseException] | None, v: BaseException | None, tb: TracebackType | None) -> bool:
        return False


def main() -> None:
    try:
        for v in gen(0):
            print(v)
    except ZeroDivisionError as e:
        print(lines(e.__traceback__))
    try:
        for v in gen2(0):
            print(v)
    except ZeroDivisionError as e:
        print(lines(e.__traceback__))
    g = gen(0)
    try:
        print(next(g))
        print(next(g))
    except ZeroDivisionError as e:
        print(lines(e.__traceback__))
    try:
        with Guard():
            print(1 // 0)
    except ZeroDivisionError as e:
        print(lines(e.__traceback__))
    with Guard():
        print("fine")
    try:
        with BadEnter():
            print("no")
    except RuntimeError as e:
        print(lines(e.__traceback__))


main()
