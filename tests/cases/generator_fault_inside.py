"""A fault inside a generator suspended in nested regions, iterated by another generator:
on its way out it runs every __exit__ and finally between it and main, innermost first,
and the generators it leaves are finished (closing them later does nothing)."""
from collections.abc import Iterator
from types import TracebackType


class Scope:
    def __init__(self, name: str) -> None:
        self.name = name

    def __enter__(self) -> "Scope":
        print("enter", self.name)
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        print("exit", self.name)


def inner(xs: list[int]) -> Iterator[int]:
    try:
        with Scope("inner"):
            for i in range(4):
                try:
                    yield xs[i]
                finally:
                    print("inner step", i)
    finally:
        print("inner finally")


def middle(xs: list[int]) -> Iterator[int]:
    try:
        for v in inner(xs):
            with Scope("middle"):
                yield v * 10
    finally:
        print("middle finally")


def main() -> None:
    try:
        for m in middle([1, 2]):
            print("got", m)
    finally:
        print("main finally")


if __name__ == "__main__":
    main()
