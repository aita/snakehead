"""Exceptions, context managers and generators, grouped: try/except/else/finally with
several clauses and `as` names; raise, bare raise, raise ... from and from None; custom
exception classes; with, several managers and an __exit__ that suppresses; @contextmanager;
generators with send, throw, close, yield from, next(g, default) and a finally cleanup;
assert, and narrowing by assert. The last statement is a failing assert (AssertionError)."""
import contextlib
from collections.abc import Generator, Iterator
from contextlib import contextmanager
from types import TracebackType


class AppError(Exception):
    pass


class NotFound(AppError):
    def __init__(self, key: str) -> None:
        super().__init__("missing " + key)
        self.key = key


class Session:
    def __init__(self, name: str, swallow: bool = False) -> None:
        self.name = name
        self.swallow = swallow

    def __enter__(self) -> "Session":
        print("enter", self.name)
        return self

    def __exit__(self, t: type[BaseException] | None, v: BaseException | None,
                 tb: TracebackType | None) -> bool:
        print("exit", self.name, t is not None)
        return self.swallow


@contextmanager
def tag(name: str) -> Iterator[str]:
    print("<" + name + ">")
    try:
        yield name.upper()
    finally:
        print("</" + name + ">")


def risky(n: int) -> int:
    if n < 0:
        raise ValueError("negative")
    if n == 0:
        raise NotFound("zero")
    return 100 // n


def catch(n: int) -> str:
    try:
        r = risky(n)
    except NotFound as e:
        return "notfound " + e.key + " " + str(e)
    except (ValueError, ZeroDivisionError) as e:
        return "value " + str(e)
    except Exception:
        return "other"
    else:
        return "ok " + str(r)
    finally:
        print("finally", n)


def chain() -> None:
    try:
        try:
            raise AppError("inner")
        except AppError as e:
            raise RuntimeError("outer") from e
    except RuntimeError as e:
        print(type(e).__name__, str(e), type(e.__cause__).__name__)


def chain_none() -> None:
    try:
        raise AppError("a")
    except AppError:
        try:
            raise RuntimeError("b") from None
        except RuntimeError as e:
            print(str(e), e.__cause__, e.__suppress_context__)


def counter(n: int) -> Generator[int, int, str]:
    total = 0
    while True:
        got = yield total
        if got == -1:
            return "done " + str(total)
        total += got
        if total >= n:
            return "limit " + str(total)


def cleanup(n: int) -> Generator[int, None, None]:
    try:
        for i in range(n):
            yield i
    finally:
        print("cleanup", n)


def inner(n: int) -> Iterator[int]:
    for i in range(n):
        yield i * 10


def outer(n: int) -> Iterator[int]:
    yield -1
    yield from inner(n)
    yield -2


def throwing() -> Generator[int, None, None]:
    try:
        yield 1
        yield 2
    except ValueError as e:
        print("caught", e)
        yield 3


def main() -> None:
    print(catch(-1), catch(0), catch(1), catch(4))
    chain()
    chain_none()

    with Session("s1") as s, Session("s2"):
        print("body", s.name)
    with Session("sup", True):
        raise AppError("swallowed")
    print("after suppress")

    with tag("t") as name:
        print("inside", name)

    g = counter(10)
    print(next(g))
    print(g.send(3))
    print(g.send(5))
    try:
        g.send(1)
    except StopIteration:
        print("stop")

    c = cleanup(2)
    print(next(c), next(c))
    c.close()
    print(list(outer(3)))

    d = inner(2)
    print(next(d, -1), next(d, -1), next(d, -1))

    th = throwing()
    print(next(th))
    print(th.throw(ValueError("boom")))
    print(next(th, None))

    x: int | None = 4
    assert x is not None
    print(x + 1)
    assert len("abc") == 3, "length"
    assert 1 < 2
    assert False, "tail assert"


main()
