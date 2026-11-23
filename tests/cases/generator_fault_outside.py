"""A fault in the body of a loop over a generator suspended in nested regions: the loop
lets go of the generator, whose close() runs its finally clauses and __exit__ calls (and
those of a generator it iterates) before the fault goes on outward."""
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
        print("exit", self.name, exc is not None)


def leaf() -> Iterator[int]:
    try:
        yield 1
        yield 2
    finally:
        print("leaf finally")


def stack() -> Iterator[int]:
    try:
        try:
            for v in leaf():
                with Scope("stack"):
                    yield v
        except BaseException as e:
            print("stack sees it")
            raise e
    finally:
        print("stack finally")


def main() -> None:
    xs = [10]
    k = 0
    for s in stack():
        print("got", s, xs[k])
        k += 1


if __name__ == "__main__":
    main()
