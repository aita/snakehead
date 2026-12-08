"""sys.exit() ends the program (G1): the generators still suspended inside a try/finally or a
with are closed after the SystemExit is handled, as CPython does, and the status is the exit's:
3 here. Inside a finally that a close runs, a with's __exit__ and an except clause see
GeneratorExit."""
import sys
from collections.abc import Iterator
from types import TracebackType
from typing import Literal


class Scope:
    def __enter__(self) -> "Scope":
        print("enter")
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> Literal[False]:
        print("exit", isinstance(exc, GeneratorExit))
        return False


def scoped() -> Iterator[int]:
    with Scope():
        yield 1


def catching() -> Iterator[int]:
    try:
        yield 1
    except BaseException as e:
        print("caught", type(e).__name__)
        raise


def main() -> None:
    s = scoped()
    print(next(s))
    c = catching()
    print(next(c))
    try:
        sys.exit(3)
    finally:
        print("finally of main")


if __name__ == "__main__":
    main()
