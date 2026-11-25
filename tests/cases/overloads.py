"""Overloaded functions (typing.overload): calls checked against the overloads in order, the
first that takes the arguments giving the call's type; one implementation, compiled once
with its own wider signature, which each call converts its arguments to and its result
from (a member of a union, an object that may be None, a smaller union). Keyword
arguments and an overload's `...` defaults (the implementation's are used)."""
from dataclasses import dataclass
from typing import overload


@dataclass
class Box:
    label: str


@overload
def double(x: int) -> int: ...
@overload
def double(x: str) -> str: ...
def double(x: int | str) -> int | str:
    if isinstance(x, int):
        return x * 2
    return x + x


@overload
def find(name: str) -> Box: ...
@overload
def find(name: str, missing_ok: bool) -> Box | None: ...
def find(name: str, missing_ok: bool = False) -> Box | None:
    if name == "" and missing_ok:
        return None
    return Box(name.upper())


@overload
def scale(x: int, by: int = ...) -> int: ...
@overload
def scale(x: float, by: int = ...) -> float: ...
def scale(x: int | float, by: int = 3) -> int | float:
    if isinstance(x, int):
        return x * by
    return x * by


@overload
def parse(text: str, as_int: bool) -> int | str: ...
@overload
def parse(text: int) -> int: ...
def parse(text: str | int, as_int: bool = True) -> int | str | float:
    if isinstance(text, int):
        return text
    if as_int:
        return int(text)
    return text


def main() -> None:
    n = double(21)
    s = double("ab")
    print(n + 1, s.upper())
    b = find("key")
    print(b.label)
    maybe = find("", True)
    print(maybe is None, find("x", missing_ok=False))
    print(scale(2), scale(1.5), scale(2, by=10), scale(x=0.5, by=4))
    v = parse("12", True)
    print(v, parse(7) + 1, parse(text="ab", as_int=False))


if __name__ == "__main__":
    main()
