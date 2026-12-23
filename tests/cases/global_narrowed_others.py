"""Optional iterators, exceptions, type objects, lists and strs of module variables, None again after
a call: checked where they are read."""

from collections.abc import Iterator


class E(Exception):
    pass


def count() -> Iterator[int]:
    yield 1
    yield 2


it: Iterator[int] | None = None
ex: Exception | None = None
ty: type[E] | None = None
xs: list[int] | None = None
s: str | None = None


def clear() -> None:
    global it, ex, ty, xs, s
    it = None
    ex = None
    ty = None
    xs = None
    s = None


def go(k: int) -> str:
    global it, ex, ty, xs, s
    it = count()
    ex = E("m")
    ty = E
    xs = [1]
    s = "s"
    if (
        it is not None
        and ex is not None
        and ty is not None
        and xs is not None
        and s is not None
    ):
        print(next(it), ex, ty.__name__, xs[0], s.upper())
        clear()
        if k == 0:
            return str(next(it))
        if k == 2:
            return type(ty()).__name__
        if k == 3:
            return str(xs[0])
        return s.upper()
    return ""


for i in [0, 2, 3, 4]:
    try:
        print(go(i))
    except (TypeError, AttributeError) as e:
        print(i, "raised")
