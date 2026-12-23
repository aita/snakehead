"""A with statement's `as` name read after the block: after a block that ran to its end, and
after one whose exception __exit__ swallowed (the name is bound before the body runs, so it is
assigned on every path out of the statement)."""
from collections.abc import Iterator
from types import TracebackType
from typing import Any


class Res:
    def __init__(self) -> None:
        self.n = 1

    def __enter__(self) -> "Res":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        pass


class N:
    def __enter__(self) -> int:
        return 1

    def __exit__(self, et: type[BaseException] | None, ev: BaseException | None, tb: Any) -> bool:
        return True


def plain() -> int:
    with Res() as r:
        print(1)
    return r.n


def swallowed() -> int:
    with N() as n:
        raise KeyError("sw")
    return n + 10


def maybe(flag: bool) -> int:
    with N() as n:
        if flag:
            raise KeyError("sw")
        print("ran", n * 2)
    return n + 20


def shared() -> int:
    with Res() as r:
        def get() -> int:
            return r.n * 3
    r.n = 5
    return get() + r.n


def gen() -> Iterator[int]:
    yield 1
    with N() as n:
        raise KeyError("x")
    yield n


print(plain(), swallowed(), maybe(True), maybe(False), shared(), list(gen()))
