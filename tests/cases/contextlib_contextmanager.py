"""@contextmanager (C7, SPEC.md 4.2): the body's exception thrown into the generator at
its yield, which swallows it, lets it through, raises it again or raises another; a generator
that does not yield or yields twice (RuntimeError); StopIteration from the body; return, break
and continue out of the body; arguments, defaults, keyword-only and *args; a method; a generic
function; @contextlib.contextmanager; nesting, several items, and use inside a generator; a
@contextmanager function nested in a function, with and without captured locals; Generator[Y]
with its defaults; a function of the program named like the generator the rewrite makes."""
import contextlib
from collections.abc import Generator, Iterator
from contextlib import contextmanager


@contextmanager
def tag(name: str) -> Iterator[str]:
    """Prints around the body."""
    print("<" + name + ">")
    try:
        yield name.upper()
    finally:
        print("</" + name + ">")


@contextmanager
def swallow(*kinds: str) -> Iterator[None]:
    try:
        yield
    except KeyError as e:
        print("swallowed", repr(e), kinds)


@contextmanager
def reraise() -> Iterator[int]:
    try:
        yield 1
    except ValueError as e:
        print("seen", e)
        raise


@contextmanager
def replace() -> Generator[int, None, None]:
    try:
        yield 2
    except ValueError as e:
        raise KeyError("replaced") from e


@contextmanager
def other() -> Iterator[int]:
    try:
        yield 3
    except ValueError:
        raise TypeError("other")


@contextmanager
def maybe(give: bool) -> Iterator[int]:
    if give:
        yield 4


@contextmanager
def twice() -> Iterator[int]:
    yield 5
    yield 6


@contextmanager
def stubborn() -> Iterator[int]:
    try:
        yield 7
    except ValueError:
        print("yields again")
        yield 8


@contextmanager
def counted(start: int, step: int = 1, *, label: str = "n") -> Iterator[int]:
    print("counted", label, start, step)
    yield start + step


@contextmanager
def first[T](items: list[T]) -> Iterator[T]:
    yield items[0]


@contextlib.contextmanager
def dotted() -> Iterator[str]:
    yield "dotted"


@contextmanager
def late_error() -> Iterator[int]:
    yield 9
    raise IndexError("after the yield")


@contextmanager
def short() -> Generator[int]:
    yield 11


def _contextmanager_tag() -> str:
    return "the program's own"


def nested(prefix: str) -> None:
    @contextmanager
    def plain() -> Iterator[int]:
        print("plain enter")
        try:
            yield 12
        finally:
            print("plain exit")

    @contextmanager
    def captured(n: int) -> Iterator[str]:
        try:
            yield prefix + str(n)
        except KeyError as e:
            print(prefix, "caught", repr(e))

    with plain() as p:
        print(p)
    with captured(1) as c:
        print(c)
    with captured(2):
        raise KeyError(prefix)


class Account:
    def __init__(self, balance: int) -> None:
        self.balance = balance

    @contextmanager
    def transaction(self, amount: int) -> Iterator[int]:
        saved = self.balance
        self.balance -= amount
        try:
            yield self.balance
        except ValueError:
            self.balance = saved
            print("rolled back to", self.balance)
        finally:
            print("transaction ends")


def inside() -> Generator[str, None, None]:
    with tag("gen") as t:
        yield t
        yield t + "!"


def returns() -> int:
    with tag("ret"):
        return 1
    return 0   # mypy too: an __exit__ that returns bool may swallow the exception


def show(e: BaseException) -> None:
    print(type(e).__name__, e, repr(e.__context__), repr(e.__cause__))


def main() -> None:
    with tag("a") as a:
        print("body", a)
    with swallow("x", "y"):
        raise KeyError("k")
    print("after swallow")
    try:
        with reraise() as one:
            print(one)
            raise ValueError("v")
    except ValueError as e:
        show(e)
    try:
        with replace():
            raise ValueError("v2")
    except KeyError as e:
        show(e)
    try:
        with other():
            raise ValueError("v3")
    except TypeError as e:
        show(e)
    try:
        with reraise():
            raise KeyError("not handled there")
    except KeyError as e:
        show(e)
    try:
        with maybe(False):
            print("not reached")
    except RuntimeError as e:
        show(e)
    with maybe(True) as m:
        print(m)
    try:
        with twice() as w:
            print(w)
    except RuntimeError as e:
        show(e)
    try:
        with stubborn():
            raise ValueError("v4")
    except RuntimeError as e:
        show(e)
    try:
        with tag("stop"):
            raise StopIteration(10)
    except StopIteration as e:
        print("StopIteration", repr(e))
    try:
        with late_error():
            print("late")
    except IndexError as e:
        show(e)
    with counted(1) as c1, counted(2, 3, label="m") as c2:
        print(c1, c2)
    with first(["x", "y"]) as f:
        print(f)
    with first([1.5]) as g:
        print(g)
    with dotted() as d:
        print(d)
    with short() as sh:
        print(sh, _contextmanager_tag())
    nested("n")
    acct = Account(100)
    with acct.transaction(30) as left:
        print("left", left)
    with acct.transaction(50):
        raise ValueError("cancel")
    print(acct.balance)
    with tag("outer"):
        with tag("inner") as i:
            print(i)
    for s in inside():
        print(s)
    print(returns())
    for k in range(3):
        with tag("loop" + str(k)):
            if k == 0:
                continue
            if k == 2:
                break
            print("k", k)
    with tag("last"):
        raise ValueError("uncaught")


main()
