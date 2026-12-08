"""contextlib's suppress, closing and nullcontext (C7, SPEC.md 4.2): suppress of several
classes, of a base class catching its subclasses, of none, nested and inside a generator;
closing() calling close() however the block ends; nullcontext() with and without a value; an
exception class held in a type[BaseException] value and tested with issubclass()."""
import sys
from collections.abc import Generator
from contextlib import closing, nullcontext, suppress
from types import TracebackType


class AppError(Exception):
    pass


class DiskError(AppError):
    pass


class Resource:
    def __init__(self, name: str) -> None:
        self.name = name
        self.closed = False

    def close(self) -> None:
        self.closed = True
        print("closed", self.name)


class Only:
    """__exit__ swallowing the classes it was given, by issubclass() of type objects."""

    def __init__(self, kind: type[BaseException], other: type[BaseException]) -> None:
        self.kind = kind
        self.other = other

    def __enter__(self) -> "Only":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> bool:
        if exc_type is None:
            return False
        caught = issubclass(exc_type, self.kind) or issubclass(exc_type, (self.other, KeyError))
        print("Only", exc_type.__name__, caught, issubclass(exc_type, AppError), issubclass(DiskError, self.kind))
        return caught


def lookups() -> Generator[int, None, None]:
    for i in range(4):
        with suppress(IndexError):
            yield [10, 20][i]
    yield -1


def main() -> None:
    with suppress(KeyError, IndexError):
        d: dict[str, int] = {}
        print(d["missing"])
    print("after KeyError")
    with suppress(LookupError):
        print([1][5])
    print("after IndexError")
    with suppress(AppError):
        raise DiskError("full")
    print("after DiskError")
    try:
        with suppress(DiskError):
            raise AppError("base")
    except AppError as e:
        print("passed", repr(e))
    try:
        with suppress():
            raise ValueError("none suppressed")
    except ValueError as e:
        print("passed", repr(e))
    with suppress(ValueError):
        with suppress(KeyError):
            raise ValueError("outer")
        print("not reached")
    zero = len(sys.argv) - 1
    with suppress(ZeroDivisionError):
        print(1 // zero)
    with suppress(KeyError):
        print("nothing raised")
    with suppress(BaseException):
        raise SystemExit(3)
    print(list(lookups()))
    r = Resource("a")
    with closing(r) as same:
        print("using", same.name, same is r)
    print(r.closed)
    try:
        with closing(Resource("b")):
            raise KeyError("b")
    except KeyError as e:
        print("after", repr(e))
    with nullcontext():
        print("nothing")
    with nullcontext(7) as seven:
        print(seven + 1)
    with nullcontext("s") as s, suppress(KeyError):
        print(s)
        raise KeyError(s)
    with Only(AppError, ValueError):
        raise DiskError("d")
    with Only(ValueError, TypeError):
        raise KeyError("k")
    try:
        with Only(ValueError, TypeError):
            raise AppError("a")
    except AppError as e:
        print("passed", repr(e))
    with suppress(KeyError):
        raise IndexError("uncaught")


main()
