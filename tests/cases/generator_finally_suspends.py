"""An exception that passes through a finally with a yield suspends there, as in CPython
(SPEC.md 7.4): the consumer gets the value the finally yields, and the exception goes on when
the generator is resumed; an operation's error (an index out of range) as well as a raise. While
the finally runs, the exception in flight is the one being handled (sys.exception()), also after
its yield, and a yield from in it runs to its end. An except clause of a generator catches an operation's error raised where it is
suspended in a try, an __exit__ is given that error, and a for loop over another generator in a
region closes it when the error leaves the loop."""
import sys
from collections.abc import Generator, Iterator
from types import TracebackType
from typing import Literal


class Scope:
    def __init__(self, name: str) -> None:
        self.name = name

    def __enter__(self) -> "Scope":
        print("enter", self.name)
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> Literal[False]:
        if exc_type is None:
            print("exit", self.name)
        else:
            print("exit", self.name, exc_type.__name__, repr(exc))
        return False


def index_through_finally(xs: list[int]) -> Iterator[int]:
    try:
        yield xs[0]
        yield xs[5]
    finally:
        print("finally sees", repr(sys.exception()))
        yield 99
        print("finally after its yield sees", repr(sys.exception()))


def raise_through_finally() -> Iterator[int]:
    try:
        yield 1
        raise KeyError("k")
    finally:
        yield 2
        print("after the finally's yield")


def nested(xs: list[int]) -> Iterator[int]:
    try:
        try:
            yield xs[3]
        finally:
            print("inner finally")
            yield -1
    finally:
        print("outer finally")
        yield -2


def caught(xs: list[int]) -> Iterator[int]:
    for i in range(3):
        try:
            yield xs[i]
        except IndexError as e:
            print("caught in the generator:", e)
            yield -i


def with_error(xs: list[int]) -> Iterator[int]:
    with Scope("w"):
        yield xs[0]
        yield xs[9]


def leaf() -> Iterator[int]:
    try:
        yield 1
        yield 2
    finally:
        print("leaf closed")


def looping(xs: list[int]) -> Iterator[int]:
    try:
        for v in leaf():
            yield v + xs[v]
    except IndexError:
        print("looping caught it")
        yield 0


def inner(n: int) -> Generator[int, None, int]:
    yield n
    yield n + 1
    return n * 10


def delegating_finally(xs: list[int]) -> Iterator[int]:
    try:
        yield xs[4]
    finally:
        r = yield from inner(len(xs))
        print("the finally's yield from gave", r, "with", repr(sys.exception()))


def finished_after(xs: list[int]) -> Generator[int, None, None]:
    yield xs[0]
    yield xs[1]


def main() -> None:
    try:
        for v in index_through_finally([7]):
            print("got", v)
    except IndexError as e:
        print("IndexError:", e)

    try:
        for v in raise_through_finally():
            print("got", v)
    except KeyError as e:
        print("KeyError:", e)

    try:
        for v in nested([1]):
            print("got", v)
    except IndexError as e:
        print("nested IndexError:", e)

    for v in caught([10, 20]):
        print("got", v)

    try:
        for v in with_error([4]):
            print("got", v)
    except IndexError as e:
        print("with IndexError:", e)

    for v in looping([0, 5]):
        print("got", v)

    try:
        for v in delegating_finally([1, 2]):
            print("got", v)
    except IndexError as e:
        print("delegating IndexError:", e)

    g = finished_after([3])
    print(next(g))
    try:
        next(g)
    except IndexError as e:
        print("IndexError:", e)
    try:
        next(g)
    except StopIteration:
        print("finished after the error")
    g.close()


if __name__ == "__main__":
    main()
