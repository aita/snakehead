"""throw() into a generator: what it handles where it is suspended is the thrown exception's
__context__, never the caller's (an except clause, a finally with an exception in flight, the
outer generator of a yield from)."""
from collections.abc import Generator


def in_except() -> Generator[int, None, None]:
    try:
        raise KeyError("k")
    except KeyError:
        yield 1


def in_finally() -> Generator[int, None, None]:
    try:
        raise KeyError("f")
    finally:
        yield 2


def inner() -> Generator[int, None, None]:
    yield 3


def outer() -> Generator[int, None, None]:
    try:
        raise KeyError("o")
    except KeyError:
        yield from inner()


def plain() -> Generator[int, None, None]:
    yield 4


def show(g: Generator[int, None, None], e: ValueError) -> None:
    print(next(g))
    try:
        g.throw(e)
    except ValueError as x:
        print(type(x).__name__, x, "| context", repr(x.__context__), "| cause", repr(x.__cause__))


def main() -> None:
    show(in_except(), ValueError("v"))
    show(in_finally(), ValueError("w"))
    show(outer(), ValueError("x"))
    show(plain(), ValueError("y"))
    try:
        raise KeyError("caller")
    except KeyError:
        show(plain(), ValueError("z"))
        show(in_except(), ValueError("u"))
        g0 = plain()
        try:
            g0.throw(ValueError("unstarted"))
        except ValueError as x:
            print("unstarted | context", repr(x.__context__))
        g1 = plain()
        for v in g1:
            print(v)
        try:
            g1.throw(ValueError("finished"))
        except ValueError as x:
            print("finished | context", repr(x.__context__))
    pre = ValueError("unset")
    try:
        try:
            raise IndexError("i")
        except IndexError:
            raise ValueError("pre")
    except ValueError as made:
        pre = made
    show(plain(), pre)
    k = KeyError("again")
    g = in_except()
    print(next(g))
    try:
        g.throw(k)
    except KeyError as x:
        print("KeyError", x, "| context", repr(x.__context__))


main()
