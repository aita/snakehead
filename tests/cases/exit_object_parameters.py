"""__exit__ whose parameters are hinted object: passed on, narrowed, assigned, captured, given to
the base, in a function and in a generator."""

from collections.abc import Callable, Iterator

kept: list[object] = []


def show(x: object) -> None:
    if x is None:
        print("none")
    elif isinstance(x, BaseException):
        print("exception", x)
    elif isinstance(x, str):
        print("str", x)
    else:
        print("other")


class Base:
    def __enter__(self) -> None:
        print("enter")

    def __exit__(self, a: object, b: object, c: object) -> bool:
        show(a)
        show(b)
        print(c is None)
        return isinstance(b, KeyError)


class Below(Base):
    def __exit__(self, a: object, b: object, c: object) -> bool:
        show(a)
        f: Callable[[], object] = lambda: b
        show(f())
        a = "changed"
        b = "b" + str(len(kept))
        junk = [str(i) for i in range(3000)]
        show(a)
        print(len(junk), isinstance(b, str), isinstance(c, str))
        print(super().__exit__(None, None, c))
        return True


class First:
    def __enter__(self) -> None:
        pass

    def __exit__(self, a: object, b: BaseException | None, c: object) -> None:
        show(a)
        print(b, a is ValueError, b is None)


class Assigned:
    """The exception's own hint, captured and assigned."""

    def __enter__(self) -> None:
        pass

    def __exit__(self, a: object, b: BaseException | None, c: object) -> None:
        f: Callable[[], bool] = lambda: b is None
        print(f(), a is None)
        b = None
        print(f(), c is None)


def use(m: Base) -> Iterator[int]:
    with m:
        yield 1
        raise ValueError("in gen")


for x in use(Below()):
    print(x)
try:
    for x in use(Base()):
        print(x)
except ValueError as e:
    print("got", e)
with First():
    pass
try:
    with First():
        raise ValueError(3)
except ValueError:
    pass
try:
    with First(), Below():
        raise KeyError("k")
    print("on")
finally:
    print("end")
try:
    with Assigned():
        raise ValueError(4)
except ValueError as e:
    print(e)
