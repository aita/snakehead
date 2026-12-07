"""A generator keeps the exception it handles across its suspensions, as CPython's does
(SPEC.md 4.2): sys.exception() after a yield inside an except clause, a bare raise there (also
in a clause without a name, and in a finally), a new raise there taking it as its context. Its
caller does not see it while the generator is suspended, and where the generator handles none
it sees its caller's. A break out of such a clause ends its handling."""
import sys
from collections.abc import Iterator


class Oops(Exception):
    pass


def handler() -> Iterator[int]:
    try:
        raise KeyError("k")
    except KeyError:
        yield 1
        print("after a yield:", repr(sys.exception()))
        yield 2
        raise


def named() -> Iterator[int]:
    try:
        raise ValueError("v")
    except ValueError as e:
        yield 1
        print("named, after a yield:", repr(sys.exception()), e is sys.exception())
        raise Oops("from the clause")


def nested() -> Iterator[int]:
    try:
        raise KeyError("outer")
    except KeyError:
        try:
            raise ValueError("inner")
        except ValueError:
            yield 1
            print("inner clause:", repr(sys.exception()))
        yield 2
        print("outer clause again:", repr(sys.exception()))
    yield 3
    print("no clause:", repr(sys.exception()))


def shows_through() -> Iterator[int]:
    yield 1
    print("the caller's:", repr(sys.exception()))
    yield 2


def in_finally() -> Iterator[int]:
    try:
        try:
            yield 1
            raise IndexError("i")
        finally:
            yield 2
            print("finally:", repr(sys.exception()))
            raise
    except IndexError as e:
        print("bare raise in a finally gave", repr(e))
        yield 3


def breaks() -> Iterator[int]:
    for i in range(3):
        try:
            raise KeyError(i)
        except KeyError:
            yield i
            if i == 1:
                break
    print("after the loop:", repr(sys.exception()))
    yield 10


def main() -> None:
    try:
        for v in handler():
            print("got", v, repr(sys.exception()))
    except KeyError as e:
        print("caught", repr(e))

    try:
        for v in named():
            print("got", v)
    except Oops as e:
        print("caught", repr(e), "context", repr(e.__context__))

    for v in nested():
        print("got", v)

    g = shows_through()
    print(next(g))
    try:
        raise LookupError("caller's")
    except LookupError:
        print(next(g))
    try:
        next(g)
    except StopIteration:
        print("done")

    for v in in_finally():
        print("got", v)

    for v in breaks():
        print("got", v)


if __name__ == "__main__":
    main()
