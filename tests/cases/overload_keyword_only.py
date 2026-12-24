"""Overloads with positional defaults and keyword-only parameters, whose results are different classes."""

from typing import Literal, overload


class A:
    pass


class B:
    pass


@overload
def op(p: str, mode: Literal["r", "w"] = "r", *, enc: str | None = None) -> A: ...
@overload
def op(p: str, mode: Literal["rb"], *, enc: None = None) -> B: ...
def op(p: str, mode: str = "r", *, enc: str | None = None) -> A | B:
    if mode == "rb":
        return B()
    return A()


@overload
def must(n: int, *, k: int) -> int: ...
@overload
def must(n: str, *, k: int = 1) -> str: ...
def must(n: int | str, *, k: int = 1) -> int | str:
    return n if isinstance(n, str) else n + k


def main() -> None:
    a = op("x", enc="utf-8")
    b: B = op("x", "rb")
    print(type(a).__name__, type(b).__name__, type(op("y")).__name__, type(op("y", "w", enc=None)).__name__)
    print(must(1, k=2), must("s"), must("s", k=4))


main()
