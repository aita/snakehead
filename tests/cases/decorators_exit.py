"""__exit__ whose parameters are hinted object, tested and kept past a collection, and decorated
__enter__ and __exit__, with object and with the usual hints."""

from collections.abc import Callable
from types import TracebackType


def log[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def w(*args: P.args, **kwargs: P.kwargs) -> R:
        print("in", f.__name__)
        r = f(*args, **kwargs)
        print("out", f.__name__)
        return r

    return w


def none(a: object) -> bool:
    return a is None


kept: list[object] = []


class Plain:
    def __enter__(self) -> int:
        return 5

    def __exit__(self, a: object, b: object, c: object) -> None:
        print("exit", a is None, none(a), none(b), none(c))
        junk = [str(i) for i in range(2000)]
        kept.append(b)
        print(len(junk), isinstance(b, ValueError), isinstance(b, KeyError))
        if isinstance(b, ValueError):
            print("args", b)


class One:
    def __enter__(self) -> "One":
        return self

    def __exit__(self, kind: object, exc: object, tb: object) -> bool:
        return isinstance(exc, KeyError)


class Logged:
    @log
    def __enter__(self) -> int:
        return 5

    @log
    def __exit__(self, a: object, b: object, c: object) -> None:
        print("exit", a is None, none(b))


class Typed:
    @log
    def __enter__(self) -> int:
        return 6

    @log
    def __exit__(
        self,
        a: type[BaseException] | None,
        b: BaseException | None,
        c: TracebackType | None,
    ) -> bool:
        print("typed", b, a is None, c is None)
        return b is not None


with Plain() as r:
    print(r)
for cm in range(2):
    try:
        with Plain():
            raise ValueError("no", cm)
    except ValueError as e:
        print(e)
with One():
    raise KeyError("k")
with Logged() as r:
    print(r)
try:
    with Logged():
        raise ValueError(1)
except ValueError as e:
    print(e)
with Typed() as r:
    raise ValueError(r)
print(len(kept), [x is None for x in kept])
