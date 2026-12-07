"""__exit__ with all three arguments (C2, SPEC.md 4.2): the class, the exception and its
traceback, or three Nones, in a function and in a generator; a true result suppresses."""
from collections.abc import Generator
from types import TracebackType


class Manager:
    def __init__(self, name: str) -> None:
        self.name = name

    def __enter__(self) -> "Manager":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> bool:
        if exc_type is None:
            print(self.name, "clean:", exc is None, tb is None)
            return False
        # (a generator's GeneratorExit from close() has no traceback entry yet: C3)
        shown = tb is not None or exc_type.__name__ == "GeneratorExit"
        print(self.name, exc_type, exc_type.__name__, repr(exc), shown)
        return self.name == "swallow"


class Quiet:
    def __enter__(self) -> "Quiet":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        if tb is not None:
            print("traceback")


def numbers() -> Generator[int, None, None]:
    with Manager("in generator"):
        yield 1
        yield 2


def main() -> None:
    with Manager("swallow"):
        raise KeyError("x")
    with Manager("plain"):
        print("body")
    try:
        with Manager("keep"):
            raise ValueError("y")
    except ValueError as e:
        print("outside", e)
    with Quiet():
        print(1)
    for n in numbers():
        print(n)
    g = numbers()
    print(next(g))
    g.close()


main()
